# 02 - The ERC-721 Standard Deep Dive

> **Goal:** Understand every detail of ERC-721 before implementing it in a Diamond

---

## What Is ERC-721?

ERC-721 is the standard for **Non-Fungible Tokens (NFTs)** on Ethereum. Unlike ERC-20 (where all tokens are identical), each ERC-721 token has a unique `tokenId` and is individually owned.

Think of it this way:
- **ERC-20:** Dollar bills -- every $1 is the same (fungible)
- **ERC-721:** Houses -- each has a unique address and different owners (non-fungible)

---

## Part 1: The Core Interface

### Ownership

```solidity
/// @notice Count all NFTs assigned to an owner
/// @param owner An address to query
/// @return The number of NFTs owned by `owner`, possibly zero
function balanceOf(address owner) external view returns (uint256);
```

**Key rules:**
- MUST revert if `owner` is `address(0)`
- Returns the count of tokens, not the tokens themselves
- A newly deployed contract returns 0 for all addresses

```solidity
/// @notice Find the owner of an NFT
/// @param tokenId The identifier for an NFT
/// @return The address of the owner of the NFT
function ownerOf(uint256 tokenId) external view returns (address);
```

**Key rules:**
- MUST revert if `tokenId` does not exist (has never been minted or has been burned)
- MUST NOT return `address(0)` for a valid token (only burned/non-existent tokens have no owner)

### Transfers

```solidity
/// @notice Transfer ownership of an NFT
/// @param from The current owner of the NFT
/// @param to The new owner
/// @param tokenId The NFT to transfer
function transferFrom(address from, address to, uint256 tokenId) external;
```

**Key rules:**
- `msg.sender` must be: the owner, an approved address, or an authorized operator
- MUST revert if `from` is not the current owner
- MUST revert if `to` is `address(0)`
- MUST revert if `tokenId` is not a valid NFT
- MUST emit `Transfer` event
- After transfer: single-token approval is cleared (but operator approvals remain)

```solidity
/// @notice Safe transfer -- checks if recipient can handle NFTs
function safeTransferFrom(address from, address to, uint256 tokenId, bytes data) external;
function safeTransferFrom(address from, address to, uint256 tokenId) external;
```

**Key rules:**
- Same rules as `transferFrom`, PLUS:
- If `to` is a contract, MUST call `onERC721Received` on `to`
- MUST revert if `onERC721Received` does not return `0x150b7a02`
- The overload without `data` passes empty bytes

**The Thinking Process:** Why two versions? The `data` parameter allows passing arbitrary information to the receiver contract. Think of it as a "memo" attached to the transfer. Most transfers don't need it, so the convenience overload without `data` exists.

### Approvals

```solidity
/// @notice Approve a single address to transfer a specific token
/// @param approved The new approved NFT controller (address(0) to clear)
/// @param tokenId The NFT to approve
function approve(address approved, uint256 tokenId) external;
```

**Key rules:**
- Caller must be the owner or an authorized operator
- MUST revert if `tokenId` is not valid
- MUST emit `Approval` event
- Setting `approved` to `address(0)` clears the approval
- The approval is for ONE token only
- Approval is cleared on transfer

```solidity
/// @notice Enable or disable an operator for all of caller's tokens
/// @param operator Address to add/remove as operator
/// @param approved True to approve, false to revoke
function setApprovalForAll(address operator, bool approved) external;
```

**Key rules:**
- Sets operator approval for ALL of `msg.sender`'s tokens (current and future)
- MUST emit `ApprovalForAll` event
- An operator can transfer any of the owner's tokens
- Multiple operators can be approved simultaneously

```solidity
/// @notice Get the approved address for a single NFT
function getApproved(uint256 tokenId) external view returns (address);

/// @notice Query if an address is an authorized operator for another address
function isApprovedForAll(address owner, address operator) external view returns (bool);
```

### Authorization Model Summary

```
WHO CAN TRANSFER TOKEN #42?

1. The owner of token #42
   - ownerOf(42) == msg.sender ✓

2. The address approved for token #42 specifically
   - getApproved(42) == msg.sender ✓

3. Any operator approved by the owner for ALL tokens
   - isApprovedForAll(ownerOf(42), msg.sender) ✓

Anyone else → REVERT
```

---

## Part 2: Events

```solidity
/// @dev Emitted when a token is transferred (including mint and burn)
///      For minting: from == address(0)
///      For burning: to == address(0)
event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);

/// @dev Emitted when a single token approval is set or cleared
event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);

/// @dev Emitted when an operator approval is set or cleared
event ApprovalForAll(address indexed owner, address indexed operator, bool approved);
```

**Important:** All three parameters in `Transfer` and `Approval` are `indexed`, enabling efficient filtering by any of them. This is crucial for indexers and marketplaces that track ownership changes.

**For our Diamond implementation:** Events are emitted by the facet code, but because facets run via `delegatecall`, the events appear as if emitted by the Diamond's address. This is correct and expected -- users see events from the Diamond address.

---

## Part 3: The Receiver Interface

```solidity
interface IERC721Receiver {
    /// @notice Handle the receipt of an NFT
    /// @param operator The address which called safeTransferFrom
    /// @param from The address which previously owned the token
    /// @param tokenId The NFT identifier
    /// @param data Additional data with no specified format
    /// @return bytes4(keccak256("onERC721Received(address,address,uint256,bytes)"))
    function onERC721Received(
        address operator,
        address from,
        uint256 tokenId,
        bytes calldata data
    ) external returns (bytes4);
}
```

**The Thinking Process:** Why does this exist? Without it, NFTs sent to a contract that doesn't expect them would be locked forever (the contract has no way to transfer them out). `safeTransferFrom` checks that the recipient contract explicitly acknowledges it can handle NFTs by returning the magic value.

**Return value:** `0x150b7a02` = `bytes4(keccak256("onERC721Received(address,address,uint256,bytes)"))`

**Re-entrancy warning:** The `onERC721Received` callback is an external call. The recipient contract could re-enter our Diamond. We MUST update all state before making this call.

---

## Part 4: Metadata Extension

```solidity
interface IERC721Metadata {
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
    function tokenURI(uint256 tokenId) external view returns (string memory);
}
```

**tokenURI:** Returns a URI pointing to a JSON file with metadata:

```json
{
    "name": "My NFT #42",
    "description": "A unique digital collectible",
    "image": "ipfs://QmXyz.../42.png",
    "attributes": [
        { "trait_type": "Color", "value": "Blue" },
        { "trait_type": "Rarity", "value": "Legendary" }
    ]
}
```

**Common implementations:**
- `baseURI + tokenId` (e.g., `https://api.example.com/nft/42`)
- `baseURI + tokenId + ".json"` (e.g., `ipfs://QmXyz.../42.json`)
- Fully on-chain (return a data URI with base64-encoded JSON)

We'll implement the `baseURI + tokenId` pattern -- it's the most common and simplest.

---

## Part 5: Enumerable Extension

```solidity
interface IERC721Enumerable {
    /// @notice Count NFTs tracked by this contract
    function totalSupply() external view returns (uint256);

    /// @notice Enumerate valid NFTs by index
    /// @param index A counter less than totalSupply()
    function tokenByIndex(uint256 index) external view returns (uint256);

    /// @notice Enumerate NFTs assigned to an owner by index
    /// @param owner An address to query
    /// @param index A counter less than balanceOf(owner)
    function tokenOfOwnerByIndex(address owner, uint256 index) external view returns (uint256);
}
```

**Gas trade-off:** Enumerable adds storage writes on every transfer (updating index mappings). This costs ~5000-20000 extra gas per transfer. Some protocols skip Enumerable for gas savings and do enumeration off-chain via events.

**For our Diamond:** Enumerable is a separate facet. If gas cost is a concern, simply don't include it in the diamondCut. The storage layout still reserves space for enumerable data.

---

## Part 6: The Transfer State Machine

Every transfer follows this exact sequence:

```
CHECKS:
  1. tokenId exists                     → revert if not
  2. from == ownerOf(tokenId)           → revert if not
  3. to != address(0)                   → revert if not
  4. msg.sender is authorized           → revert if not
     (owner, approved, or operator)

EFFECTS:
  5. Clear single-token approval        → delete tokenApprovals[tokenId]
  6. Update balances                    → balances[from]--, balances[to]++
  7. Update ownership                   → owners[tokenId] = to
  8. Update enumerable indexes          → if enumerable is active
  9. Emit Transfer event

INTERACTIONS (safe transfers only):
  10. If to is a contract, call onERC721Received
      → revert if it doesn't return the magic value
```

This follows the **checks-effects-interactions** pattern -- all state changes happen before any external calls, preventing re-entrancy attacks.

---

## Part 7: Minting and Burning

Minting and burning are NOT part of the ERC-721 standard -- they're protocol-specific. But they follow conventions:

### Mint

```
1. tokenId must not already exist      → revert if owners[tokenId] != address(0)
2. to != address(0)                    → revert if zero address
3. Update balances                     → balances[to]++
4. Set ownership                       → owners[tokenId] = to
5. Update enumerable indexes           → add to allTokens, ownedTokens
6. Emit Transfer(address(0), to, id)   → from=0 signals mint
```

### Burn

```
1. tokenId must exist                  → revert if not
2. Clear approval                      → delete tokenApprovals[tokenId]
3. Update balances                     → balances[owner]--
4. Delete ownership                    → delete owners[tokenId]
5. Update enumerable indexes           → remove from allTokens, ownedTokens
6. Emit Transfer(owner, address(0), id) → to=0 signals burn
```

---

## Part 8: How This Maps to Diamond Facets

```
ERC721Facet:
  ├── balanceOf()           → reads s.balances
  ├── ownerOf()             → reads s.owners
  ├── transferFrom()        → calls LibERC721._transfer()
  ├── safeTransferFrom(x2)  → calls LibERC721._safeTransfer()
  ├── approve()             → writes s.tokenApprovals
  ├── setApprovalForAll()   → writes s.operatorApprovals
  ├── getApproved()         → reads s.tokenApprovals
  └── isApprovedForAll()    → reads s.operatorApprovals

ERC721MetadataFacet:
  ├── name()                → reads s.name
  ├── symbol()              → reads s.symbol
  └── tokenURI()            → reads s.baseURI + converts tokenId to string

ERC721EnumerableFacet:
  ├── totalSupply()         → reads s.allTokens.length
  ├── tokenByIndex()        → reads s.allTokens[index]
  └── tokenOfOwnerByIndex() → reads s.ownedTokens[owner][index]

ERC721MintFacet:
  ├── mint()                → calls LibERC721._mint()
  └── safeMint()            → calls LibERC721._safeMint()

LibERC721 (shared library):
  ├── erc721Storage()       → returns storage pointer
  ├── _ownerOf()            → internal owner lookup
  ├── _exists()             → internal existence check
  ├── _isApprovedOrOwner()  → internal authorization check
  ├── _transfer()           → internal transfer logic
  ├── _mint()               → internal mint logic
  ├── _safeMint()           → internal safe mint logic
  ├── _burn()               → internal burn logic
  ├── _checkOnERC721Received() → safe transfer callback
  ├── _addTokenToAllEnumeration()
  ├── _removeTokenFromAllEnumeration()
  ├── _addTokenToOwnerEnumeration()
  ├── _removeTokenFromOwnerEnumeration()
  └── _toString()           → uint256 to string conversion for tokenURI
```

---

## Key Takeaways

1. ERC-721 has 9 required functions, 3 events, and 2 optional extensions (Metadata, Enumerable).

2. The authorization model has three levels: owner, single-token approval, operator approval.

3. `safeTransferFrom` makes an external callback -- follow checks-effects-interactions to prevent re-entrancy.

4. Minting emits `Transfer(address(0), to, tokenId)`. Burning emits `Transfer(owner, address(0), tokenId)`.

5. Enumerable adds gas overhead to every transfer. In a Diamond, it's a separate facet that can be added/removed.

6. All ERC-721 logic goes into `LibERC721`. Facets are thin wrappers that call library functions.

---

## What's Next

In [Chapter 03](./03-implementation-guide.md), we build everything. Every file, every function, every line -- with explanations of why each decision was made.
