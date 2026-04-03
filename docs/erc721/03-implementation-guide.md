# 03 - Implementation Guide: Building the ERC-721 Diamond Step by Step

> **Goal:** Walk through every file we created, explaining every decision

---

## The File Map

```
contracts/
├── interfaces/
│   ├── IERC721.sol                  -- Core ERC-721 interface (9 functions, 3 events)
│   ├── IERC721Metadata.sol          -- name(), symbol(), tokenURI()
│   ├── IERC721Enumerable.sol        -- totalSupply(), tokenByIndex(), tokenOfOwnerByIndex()
│   └── IERC721Receiver.sol          -- onERC721Received() for safe transfers
├── libraries/
│   └── LibERC721.sol                -- ALL storage + internal logic (~310 lines)
├── facets/
│   ├── ERC721Facet.sol              -- Core transfer/approval functions
│   ├── ERC721MetadataFacet.sol      -- Metadata functions + setBaseURI
│   ├── ERC721EnumerableFacet.sol    -- Enumeration functions
│   └── ERC721MintFacet.sol          -- Mint/burn functions (owner-only)
├── upgradeInitializers/
│   └── ERC721Init.sol               -- Initialization during diamondCut
test/
└── ERC721Diamond.t.sol              -- 46 tests covering all functionality
```

---

## Part 1: The Interfaces

We created four interface files. These define the contract that our Diamond presents to the world.

### IERC721.sol -- The Core

```solidity
interface IERC721 {
    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);

    function balanceOf(address owner) external view returns (uint256 balance);
    function ownerOf(uint256 tokenId) external view returns (address owner);
    function safeTransferFrom(address from, address to, uint256 tokenId, bytes calldata data) external;
    function safeTransferFrom(address from, address to, uint256 tokenId) external;
    function transferFrom(address from, address to, uint256 tokenId) external;
    function approve(address to, uint256 tokenId) external;
    function setApprovalForAll(address operator, bool _approved) external;
    function getApproved(uint256 tokenId) external view returns (address operator);
    function isApprovedForAll(address owner, address operator) external view returns (bool);
}
```

**Why separate interfaces?** Each extension (Metadata, Enumerable) is optional. A Diamond can include core ERC-721 without Enumerable to save gas on transfers. Separate interfaces = separate facets = maximum modularity.

### IERC721Receiver.sol -- Safe Transfer Callback

```solidity
interface IERC721Receiver {
    function onERC721Received(
        address operator, address from, uint256 tokenId, bytes calldata data
    ) external returns (bytes4);
}
```

Any contract that wants to receive NFTs via `safeTransferFrom` must implement this. The return value `0x150b7a02` (the selector of `onERC721Received`) confirms acceptance.

---

## Part 2: LibERC721.sol -- The Core Engine

This is the most important file. It contains ALL ERC-721 state and logic.

### Storage Design

```solidity
bytes32 constant ERC721_STORAGE_POSITION = keccak256("erc721.storage");

struct ERC721Storage {
    // Metadata
    string name;
    string symbol;
    string baseURI;

    // Core state
    mapping(uint256 => address) owners;           // tokenId -> owner
    mapping(address => uint256) balances;          // owner -> count
    mapping(uint256 => address) tokenApprovals;    // tokenId -> approved
    mapping(address => mapping(address => bool)) operatorApprovals;

    // Enumerable state
    uint256[] allTokens;
    mapping(uint256 => uint256) allTokensIndex;
    mapping(address => mapping(uint256 => uint256)) ownedTokens;
    mapping(uint256 => uint256) ownedTokensIndex;

    // Mint control
    uint256 currentTokenId;
    uint256 maxSupply;
}
```

**Key design decisions:**

1. **Single struct:** All ERC-721 data in one struct at one namespaced position. Any facet can access any field.

2. **`owners` mapping:** Maps tokenId -> owner address. If `owners[tokenId] == address(0)`, the token doesn't exist.

3. **`balances` mapping:** Tracks count per owner. Avoids iterating the owners mapping.

4. **Dual enumerable tracking:**
   - `allTokens` + `allTokensIndex`: Global token enumeration
   - `ownedTokens` + `ownedTokensIndex`: Per-owner token enumeration
   - Both use swap-and-pop for O(1) removal

5. **`currentTokenId`:** Auto-incrementing counter for mint. Starts at 0, first token is ID 1.

6. **`maxSupply`:** 0 means unlimited. Non-zero enforces a cap.

### Authorization System

```solidity
function _isAuthorized(address owner, address spender, uint256 tokenId) 
    internal view returns (bool) 
{
    return spender != address(0) && (
        spender == owner ||                           // Owner themselves
        s.operatorApprovals[owner][spender] ||       // Operator for all tokens
        s.tokenApprovals[tokenId] == spender         // Approved for this specific token
    );
}
```

Three levels of authorization, checked in order:
1. Is the spender the owner?
2. Is the spender an approved operator for the owner?
3. Is the spender approved for this specific token?

### The Transfer Flow

```solidity
function _transfer(address from, address to, uint256 tokenId) internal {
    // 1. Verify ownership
    address previousOwner = _requireOwned(tokenId);
    if (previousOwner != from) revert ERC721IncorrectOwner(...);
    
    // 2. Verify recipient
    if (to == address(0)) revert ERC721InvalidReceiver(address(0));
    
    // 3. Clear approval (effects before interactions)
    _approve(address(0), tokenId, address(0), false);
    
    // 4. Remove from old owner's enumeration (before balance change)
    _removeTokenFromOwnerEnumeration(from, tokenId);
    
    // 5. Update balances and ownership
    s.balances[from] -= 1;
    s.balances[to] += 1;
    s.owners[tokenId] = to;
    
    // 6. Add to new owner's enumeration (after balance change)
    _addTokenToOwnerEnumeration(to, tokenId);
    
    // 7. Emit event
    emit Transfer(from, to, tokenId);
}
```

**Ordering matters:**
- `_removeTokenFromOwnerEnumeration` is called BEFORE decrementing `balances[from]` because it uses the current balance as the array length
- `_addTokenToOwnerEnumeration` is called AFTER incrementing `balances[to]` because it uses `balances[to] - 1` as the new index

### The Swap-and-Pop for Enumerable

When removing a token from an owner's list:

```
Owner Alice has tokens at indexes: [tokenA=0, tokenB=1, tokenC=2]
Remove tokenB (index 1):

Step 1: lastIndex = balances[alice] - 1 = 2
Step 2: tokenIndex = ownedTokensIndex[tokenB] = 1
Step 3: lastToken = ownedTokens[alice][2] = tokenC
Step 4: ownedTokens[alice][1] = tokenC  (overwrite tokenB with last)
Step 5: ownedTokensIndex[tokenC] = 1     (update tokenC's index)
Step 6: delete ownedTokens[alice][2]      (remove last slot)
Step 7: delete ownedTokensIndex[tokenB]   (clean up removed token)

Result: [tokenA=0, tokenC=1]
```

This is O(1) removal -- the same pattern used in `LibDiamond.removeFunction()`.

### Safe Transfer Callback

```solidity
function _checkOnERC721Received(
    address from, address to, uint256 tokenId, bytes memory data
) internal {
    if (to.code.length > 0) {  // Only check if 'to' is a contract
        try IERC721Receiver(to).onERC721Received(msg.sender, from, tokenId, data) 
            returns (bytes4 retval) 
        {
            if (retval != IERC721Receiver.onERC721Received.selector) {
                revert ERC721InvalidReceiver(to);
            }
        } catch (bytes memory reason) {
            if (reason.length == 0) {
                revert ERC721InvalidReceiver(to);
            } else {
                assembly { revert(add(32, reason), mload(reason)) }
            }
        }
    }
}
```

**Logic flow:**
1. Check if `to` is a contract (`code.length > 0`). EOAs don't need the check.
2. Call `onERC721Received` on the recipient contract.
3. If it returns the correct magic value (`0x150b7a02`), accept.
4. If it returns wrong value, revert.
5. If the call reverts, bubble up the revert reason.

**Security note:** This external call happens AFTER all state changes (`_transfer` completes first). This follows checks-effects-interactions to prevent re-entrancy.

---

## Part 3: The Facets

### ERC721Facet.sol -- Core (9 functions)

Every function is a thin wrapper:

```solidity
function transferFrom(address from, address to, uint256 tokenId) external override {
    address owner = LibERC721._requireOwned(tokenId);
    LibERC721._checkAuthorized(owner, msg.sender, tokenId);
    LibERC721._transfer(from, to, tokenId);
}
```

**Pattern:** Check -> Authorize -> Execute. The facet does the checks and authorization, then calls the library for the state change.

**`safeTransferFrom` overloads:** There are two -- one with `bytes data` and one without. The one without calls the one with, passing empty bytes:

```solidity
function safeTransferFrom(address from, address to, uint256 tokenId) external override {
    safeTransferFrom(from, to, tokenId, "");
}
```

### ERC721MetadataFacet.sol (4 functions)

```solidity
function tokenURI(uint256 tokenId) external view override returns (string memory) {
    LibERC721._requireOwned(tokenId);  // Revert if token doesn't exist
    string memory base = s.baseURI;
    if (bytes(base).length > 0) {
        return string(abi.encodePacked(base, LibERC721._toString(tokenId)));
    }
    return "";
}
```

**`setBaseURI`:** Owner-only function using `LibDiamond.enforceIsContractOwner()`. This lets the Diamond owner change the metadata URI without upgrading the facet.

### ERC721EnumerableFacet.sol (3 functions)

Pure reads from storage:

```solidity
function totalSupply() external view override returns (uint256) {
    return LibERC721.erc721Storage().allTokens.length;
}
```

### ERC721MintFacet.sol (5 functions)

All owner-only. Provides:
- `mint(address)` -- auto-increment ID
- `safeMint(address)` -- auto-increment + receiver check
- `safeMint(address, bytes)` -- with callback data
- `mintWithId(address, uint256)` -- specific token ID
- `burn(uint256)` -- destroy a token

---

## Part 4: ERC721Init.sol -- The Initializer

```solidity
function init(string memory _name, string memory _symbol, uint256 _maxSupply) external {
    // Register ERC-165 interfaces
    LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
    ds.supportedInterfaces[type(IERC165).interfaceId] = true;
    ds.supportedInterfaces[type(IDiamondCut).interfaceId] = true;
    ds.supportedInterfaces[type(IDiamondLoupe).interfaceId] = true;
    ds.supportedInterfaces[type(IERC173).interfaceId] = true;
    ds.supportedInterfaces[type(IERC721).interfaceId] = true;
    ds.supportedInterfaces[type(IERC721Metadata).interfaceId] = true;
    ds.supportedInterfaces[type(IERC721Enumerable).interfaceId] = true;

    // Initialize ERC-721 state
    LibERC721.ERC721Storage storage s = LibERC721.erc721Storage();
    s.name = _name;
    s.symbol = _symbol;
    s.maxSupply = _maxSupply;
}
```

**Called during `diamondCut` via delegatecall.** This means:
- `LibDiamond.diamondStorage()` accesses the Diamond's storage
- `LibERC721.erc721Storage()` accesses the Diamond's ERC-721 storage
- All writes go to the Diamond's storage

**Why register ALL interfaces here?** This init replaces the original `DiamondInit.sol` -- it registers both the core Diamond interfaces AND the ERC-721 interfaces in one atomic operation.

---

## Part 5: Testing Strategy

Our test file has **46 tests** covering:

| Category | Tests | What They Verify |
|----------|-------|-----------------|
| ERC-165 | 4 | Interface support for ERC721, Metadata, Enumerable, ERC165 |
| Metadata | 4 | name, symbol, tokenURI with baseURI, revert for nonexistent |
| Minting | 7 | Auto-increment, specific ID, owner-only, zero address, safe mint to EOA/receiver/non-receiver |
| Transfers | 7 | Owner transfer, approved, operator, clears approval, unauthorized, wrong from, zero address |
| Safe transfers | 3 | EOA, receiver contract, non-receiver revert |
| Approvals | 5 | Single approval, operator approval, reverts for unauthorized, zero operator |
| Enumerable | 5 | totalSupply, tokenByIndex, tokenOfOwnerByIndex, updates on transfer, out of bounds |
| Burn | 3 | Burn success, nonexistent revert, ownerOf revert after burn |
| Loupe | 2 | All facets visible, ERC721 selectors visible |
| Events | 4 | Transfer on mint, Transfer on transfer, Approval, ApprovalForAll |

### Test Setup

```solidity
function setUp() public {
    // 1. Deploy core Diamond with DiamondCutFacet
    dCutFacet = new DiamondCutFacet();
    diamond = new Diamond(owner, address(dCutFacet));

    // 2. Deploy all facets
    dLoupe = new DiamondLoupeFacet();
    ownerF = new OwnershipFacet();
    erc721Facet = new ERC721Facet();
    metadataFacet = new ERC721MetadataFacet();
    enumerableFacet = new ERC721EnumerableFacet();
    mintFacet = new ERC721MintFacet();
    erc721Init = new ERC721Init();

    // 3. Build FacetCut array (6 facets with their selectors)
    FacetCut[] memory cuts = new FacetCut[](6);
    // ... specify selectors for each facet ...

    // 4. Execute diamondCut with ERC721Init
    IDiamondCut(address(diamond)).diamondCut(
        cuts,
        address(erc721Init),
        abi.encodeCall(ERC721Init.init, ("DiamondNFT", "DNFT", 10000))
    );
}
```

### Mock Contracts for Safe Transfer Testing

```solidity
// Accepts NFTs (returns correct magic value)
contract ERC721ReceiverMock is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata)
        external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }
}

// Rejects NFTs (returns wrong value)
contract ERC721ReceiverRejecter is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata)
        external pure returns (bytes4) {
        return 0xdeadbeef;
    }
}

// Has no onERC721Received at all
contract NonReceiver {}
```

---

## Part 6: How the Diamond Sees This

From the outside, the Diamond looks like a single ERC-721 contract. Block explorers, marketplaces (OpenSea), and wallets interact with the Diamond address and see a standard NFT interface.

```
External view:
  Diamond at 0x1234 implements:
    - ERC-721 (transfers, approvals)
    - ERC-721 Metadata (name, symbol, tokenURI)
    - ERC-721 Enumerable (totalSupply, etc.)
    - ERC-165 (supportsInterface)
    - ERC-173 (ownership)
    - IDiamondCut (upgrades)
    - IDiamondLoupe (introspection)

Internal structure:
  0x1234 (Diamond) routes calls to:
    0xAAAA (ERC721Facet)         -- 9 selectors
    0xBBBB (ERC721MetadataFacet) -- 4 selectors
    0xCCCC (ERC721EnumerableFacet) -- 3 selectors
    0xDDDD (ERC721MintFacet)     -- 5 selectors
    0xEEEE (DiamondCutFacet)     -- 1 selector
    0xFFFF (DiamondLoupeFacet)   -- 5 selectors
    0x1111 (OwnershipFacet)      -- 2 selectors
```

---

## Key Takeaways

1. **LibERC721 does all the work.** Facets are thin wrappers (5-15 lines each function). This centralizes logic and makes facets cheap to deploy.

2. **Storage ordering in enumerable is critical.** `_removeTokenFromOwnerEnumeration` must run before balance decrement; `_addTokenToOwnerEnumeration` must run after balance increment.

3. **Safe transfers use checks-effects-interactions.** All state changes complete before the `onERC721Received` callback.

4. **The init contract registers ALL interfaces.** Both Diamond core and ERC-721 interfaces are set up atomically during the single `diamondCut`.

5. **Selectors must be specified explicitly.** Due to event duplication between IERC721 and LibERC721, the genSelectors.js FFI approach produces warnings. Manual selector specification is cleaner.

---

## What's Next

In [Chapter 04](./04-testing-deployment.md), we cover how to run the tests, deploy to a testnet, and verify the Diamond on Etherscan.
