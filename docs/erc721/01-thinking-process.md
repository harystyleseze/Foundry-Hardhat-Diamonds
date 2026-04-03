# 01 - The Thinking Process: Designing an ERC-721 Diamond

> **Goal:** Before writing a single line of code, think through every architectural decision

---

## The Starting Question

We have a working Diamond proxy template with:
- `Diamond.sol` -- the proxy with fallback routing
- `LibDiamond.sol` -- core Diamond logic (cuts, storage, ownership)
- `DiamondCutFacet.sol` -- upgrade interface
- `DiamondLoupeFacet.sol` -- introspection interface
- `OwnershipFacet.sol` -- ERC-173 ownership

We want to add **ERC-721 (NFT) functionality** as facets. The Diamond should behave exactly like a standard ERC-721 from the outside -- any wallet, marketplace, or dApp should be able to interact with it normally.

---

## Step 1: What Does ERC-721 Require?

Before designing anything Diamond-specific, we must understand the full ERC-721 specification. A protocol engineer always starts with the standard.

### Required Functions (MUST implement)

```solidity
// Core ERC-721
function balanceOf(address owner) external view returns (uint256);
function ownerOf(uint256 tokenId) external view returns (address);
function safeTransferFrom(address from, address to, uint256 tokenId, bytes data) external;
function safeTransferFrom(address from, address to, uint256 tokenId) external;
function transferFrom(address from, address to, uint256 tokenId) external;
function approve(address to, uint256 tokenId) external;
function setApprovalForAll(address operator, bool approved) external;
function getApproved(uint256 tokenId) external view returns (address);
function isApprovedForAll(address owner, address operator) external view returns (bool);
```

### Required Events

```solidity
event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
event ApprovalForAll(address indexed owner, address indexed operator, bool approved);
```

### Required Interface

```solidity
// ERC-165: Must return true for these interface IDs
supportsInterface(0x80ac58cd) == true  // ERC-721
supportsInterface(0x01ffc9a7) == true  // ERC-165 (already supported)
```

### ERC-721 Receiver Interface

When transferring to a contract via `safeTransferFrom`, the recipient MUST implement:

```solidity
function onERC721Received(address operator, address from, uint256 tokenId, bytes data)
    external returns (bytes4);
// Must return: 0x150b7a02 (the selector of onERC721Received)
```

### Optional Extensions (We'll Implement These Too)

**ERC-721 Metadata:**
```solidity
function name() external view returns (string);
function symbol() external view returns (string);
function tokenURI(uint256 tokenId) external view returns (string);
```

**ERC-721 Enumerable:**
```solidity
function totalSupply() external view returns (uint256);
function tokenOfOwnerByIndex(address owner, uint256 index) external view returns (uint256);
function tokenByIndex(uint256 index) external view returns (uint256);
```

---

## Step 2: How Do We Split This into Facets?

This is the key Diamond design question. We need to decide how to partition the ERC-721 functionality across facets.

### Design Principles

1. **Group by concern:** Functions that are tightly related should be in the same facet
2. **Keep facets focused:** Each facet should have a clear, single responsibility
3. **Shared storage via library:** All facets access the same storage through a shared library
4. **Stay under 24KB per facet:** Not a concern here (our facets will be small), but good practice

### Our Facet Design

```
Facet                          Functions                              Why Separate?
─────                          ─────────                              ──────────────
ERC721Facet                    balanceOf, ownerOf,                    Core transfer/approval logic.
                               transferFrom, safeTransferFrom(x2),    This is the heart of ERC-721.
                               approve, setApprovalForAll,
                               getApproved, isApprovedForAll

ERC721EnumerableFacet          totalSupply, tokenOfOwnerByIndex,      Optional extension. Can be
                               tokenByIndex                           added/removed independently.

ERC721MetadataFacet            name, symbol, tokenURI                 Metadata can be upgraded
                                                                      without touching transfer logic.

ERC721MintFacet                mint, safeMint                         Minting is a protocol-specific
                                                                      concern. Separating it allows
                                                                      changing mint logic (pricing,
                                                                      allowlists) without touching
                                                                      core ERC-721.
```

### Why Not One Big Facet?

We COULD put everything in one facet. But the Diamond pattern's power is modularity:

- **Upgrade just minting:** Change from free mint to paid mint without touching transfers
- **Add/remove enumerable:** Enumerable adds gas cost to every transfer. If you don't need it, remove the facet
- **Upgrade metadata:** Change tokenURI logic (on-chain vs off-chain, new base URI) independently
- **Future extensions:** Add ERC-4907 (rental), ERC-2981 (royalties) as new facets

---

## Step 3: How Do We Design Storage?

This is the most critical decision. With multiple facets sharing the Diamond's storage, we must prevent collisions.

### The Diamond Storage Approach

We create a library (`LibERC721`) that defines a storage struct at a keccak256-hashed position:

```solidity
library LibERC721 {
    bytes32 constant ERC721_STORAGE_POSITION = keccak256("erc721.storage");

    struct ERC721Storage {
        // Metadata
        string name;
        string symbol;
        string baseURI;

        // Core ERC-721 state
        mapping(uint256 => address) owners;           // tokenId -> owner
        mapping(address => uint256) balances;          // owner -> token count
        mapping(uint256 => address) tokenApprovals;    // tokenId -> approved address
        mapping(address => mapping(address => bool)) operatorApprovals;  // owner -> operator -> approved

        // Enumerable extension state
        uint256[] allTokens;                           // all token IDs
        mapping(uint256 => uint256) allTokensIndex;    // tokenId -> index in allTokens
        mapping(address => mapping(uint256 => uint256)) ownedTokens;    // owner -> index -> tokenId
        mapping(uint256 => uint256) ownedTokensIndex;  // tokenId -> index in owner's list

        // Mint control
        uint256 currentTokenId;                        // auto-incrementing token ID
        uint256 maxSupply;                             // maximum tokens that can be minted
    }

    function erc721Storage() internal pure returns (ERC721Storage storage s) {
        bytes32 position = ERC721_STORAGE_POSITION;
        assembly {
            s.slot := position
        }
    }
}
```

### Why This Layout?

1. **Everything in one struct:** All ERC-721 state is co-located. Any facet can access any field.
2. **Namespaced at keccak256("erc721.storage"):** Can't collide with Diamond core storage (`keccak256("diamond.standard.diamond.storage")`) or any future facet storage.
3. **Enumerable data included:** Even if we don't deploy the Enumerable facet, the storage slots are reserved. If we add Enumerable later, the data structures are ready.
4. **Mint control fields:** `currentTokenId` and `maxSupply` are protocol-specific but stored centrally.

### Storage Slot Visualization

```
Storage Space (2^256 slots):
┌────────────────────────────────────────────────────────────┐
│  Slot 0-N:        [UNUSED -- no facet should use these]    │
│  ...                                                       │
│  keccak256("diamond.standard.diamond.storage"):             │
│    ├── selectorToFacetAndPosition mapping                  │
│    ├── facetFunctionSelectors mapping                      │
│    ├── facetAddresses array                                │
│    ├── supportedInterfaces mapping                         │
│    └── contractOwner                                       │
│  ...                                                       │
│  keccak256("erc721.storage"):                               │
│    ├── name (string)                                       │
│    ├── symbol (string)                                     │
│    ├── baseURI (string)                                    │
│    ├── owners mapping                                      │
│    ├── balances mapping                                    │
│    ├── tokenApprovals mapping                              │
│    ├── operatorApprovals mapping                           │
│    ├── allTokens array                                     │
│    ├── allTokensIndex mapping                              │
│    ├── ownedTokens mapping                                 │
│    ├── ownedTokensIndex mapping                            │
│    ├── currentTokenId                                      │
│    └── maxSupply                                           │
│  ...                                                       │
│  [Rest of 2^256 space -- available for future facets]       │
└────────────────────────────────────────────────────────────┘
```

---

## Step 4: What Internal Logic Do We Need?

Several ERC-721 operations are shared across facets. We put these in the library:

### Shared Logic in LibERC721

```
Function                    Used By                  Purpose
────────                    ───────                  ───────
_ownerOf(tokenId)          All facets               Get token owner (revert if non-existent)
_exists(tokenId)           All facets               Check if token exists
_isApprovedOrOwner(        ERC721Facet              Authorization check for transfers
  spender, tokenId)
_transfer(from, to, id)    ERC721Facet, MintFacet   Core transfer logic
_mint(to, tokenId)         MintFacet                Create new token
_burn(tokenId)             MintFacet (future)       Destroy token
_safeMint(to, tokenId,     MintFacet                Mint + receiver check
  data)
_checkOnERC721Received()   ERC721Facet, MintFacet   Safe transfer callback
_addTokenToEnumeration()   LibERC721 (internal)     Update enumerable indexes on mint/transfer
_removeTokenFromEnumeration() LibERC721 (internal)  Update enumerable indexes on burn/transfer
_baseURI()                 MetadataFacet            Get base URI for token URIs
```

### The Key Insight: Library Does the Heavy Lifting

Just like `LibDiamond` does all the work and `DiamondCutFacet` is a thin wrapper, `LibERC721` will do all the work and our facets will be thin wrappers:

```solidity
// Facet (thin wrapper):
function transferFrom(address from, address to, uint256 tokenId) external {
    LibERC721.transferFrom(from, to, tokenId);
}

// Library (all the logic):
function transferFrom(address from, address to, uint256 tokenId) internal {
    // authorization checks
    // state updates
    // enumerable updates
    // event emission
}
```

---

## Step 5: What About ERC-165 Integration?

The Diamond already has ERC-165 support via `DiamondLoupeFacet.supportsInterface()`. We need to register the ERC-721 interface IDs during initialization:

```solidity
// In our ERC721Init contract (called during diamondCut):
function init(string memory _name, string memory _symbol, uint256 _maxSupply) external {
    // Register ERC-721 interfaces with the Diamond
    LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
    ds.supportedInterfaces[type(IERC721).interfaceId] = true;           // 0x80ac58cd
    ds.supportedInterfaces[type(IERC721Metadata).interfaceId] = true;   // 0x5b5e139f
    ds.supportedInterfaces[type(IERC721Enumerable).interfaceId] = true; // 0x780e9d63

    // Initialize ERC-721 state
    LibERC721.ERC721Storage storage s = LibERC721.erc721Storage();
    s.name = _name;
    s.symbol = _symbol;
    s.maxSupply = _maxSupply;
}
```

---

## Step 6: The Complete File Map

Here's every file we'll create:

```
contracts/
├── interfaces/
│   ├── IERC721.sol                    -- Core ERC-721 interface
│   ├── IERC721Metadata.sol            -- Metadata extension interface
│   ├── IERC721Enumerable.sol          -- Enumerable extension interface
│   └── IERC721Receiver.sol            -- Safe transfer receiver interface
├── libraries/
│   └── LibERC721.sol                  -- All ERC-721 storage + internal logic
├── facets/
│   ├── ERC721Facet.sol                -- Core transfer/approval functions
│   ├── ERC721MetadataFacet.sol        -- name, symbol, tokenURI
│   ├── ERC721EnumerableFacet.sol      -- totalSupply, tokenByIndex, etc.
│   └── ERC721MintFacet.sol            -- mint, safeMint (owner-only)
└── upgradeInitializers/
    └── ERC721Init.sol                 -- Initialization during diamondCut

test/
└── ERC721Diamond.t.sol                -- Complete Foundry test suite
```

---

## Step 7: The Deployment Flow

```
1. Diamond is already deployed with core facets (DiamondCut, Loupe, Ownership)

2. Deploy new contracts:
   - ERC721Facet
   - ERC721MetadataFacet
   - ERC721EnumerableFacet
   - ERC721MintFacet
   - ERC721Init

3. Build FacetCut array:
   [
     { ERC721Facet, Add, [balanceOf, ownerOf, transferFrom, ...] },
     { ERC721MetadataFacet, Add, [name, symbol, tokenURI] },
     { ERC721EnumerableFacet, Add, [totalSupply, tokenByIndex, tokenOfOwnerByIndex] },
     { ERC721MintFacet, Add, [mint, safeMint] }
   ]

4. Execute diamondCut with ERC721Init:
   diamondCut(cuts, ERC721Init.address, abi.encodeCall(
       ERC721Init.init, ("MyNFT", "MNFT", 10000)
   ))

5. Result: The Diamond now behaves as a full ERC-721 NFT contract!
   Users call: Diamond.mint(), Diamond.transferFrom(), etc.
   Marketplaces see: a standard ERC-721 at the Diamond's address.
```

---

## Step 8: Thinking About Edge Cases

Before coding, a protocol engineer considers:

1. **Re-entrancy:** `safeTransferFrom` calls `onERC721Received` on the recipient -- external call. Can the recipient re-enter our contract? Yes. We must update state BEFORE the external call (checks-effects-interactions pattern).

2. **Zero address checks:** `transferFrom` to `address(0)` should revert. `mint` to `address(0)` should revert.

3. **Non-existent tokens:** `ownerOf` for a non-existent token should revert, not return `address(0)`.

4. **Self-approval:** Can an owner approve themselves? The standard doesn't forbid it but it's pointless. Most implementations revert.

5. **Transfer to self:** Can a token be transferred to its current owner? Yes, this is valid (approval is still consumed).

6. **Enumerable consistency:** Every mint, transfer, and burn must update the enumerable indexes. Missing an update corrupts enumeration.

7. **Token ID overflow:** Using an auto-increment `currentTokenId`. With uint256, overflow is practically impossible (2^256 tokens).

---

## Key Takeaways

1. **Start with the standard.** ERC-721 has specific requirements. Understand them before designing.

2. **Split by concern.** Core transfers, metadata, enumerable, and minting are separate concerns = separate facets.

3. **Centralize storage in a library.** `LibERC721` holds the storage struct and all internal logic. Facets are thin wrappers.

4. **Namespace your storage.** `keccak256("erc721.storage")` prevents collisions with Diamond core storage and future facets.

5. **Register ERC-165 interfaces.** The Diamond's `supportsInterface` must return true for ERC-721 interface IDs.

6. **Think about edge cases before coding.** Re-entrancy, zero addresses, non-existent tokens, enumerable consistency.

---

## What's Next

In [Chapter 02](./02-erc721-standard-deep-dive.md), we'll deep-dive into the ERC-721 standard itself -- every function, every event, every edge case -- before we start implementing.
