# 08 - The Diamond Standard (EIP-2535) -- Architecture and Concepts

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 07 - Minimal Proxies](./07-minimal-proxy-clones.md) (and all prior chapters)
> **Goal:** Understand why Diamonds exist, their architecture, and every concept before looking at code

---

## Why Does This Exist?

Every proxy pattern we've studied so far has a fundamental limitation: **one proxy points to one implementation**. This creates three problems:

### Problem 1: The 24KB Contract Size Limit

Ethereum limits contract bytecode to 24,576 bytes (EIP-170). For a complex DeFi protocol with dozens of functions, you hit this wall fast. With a single-implementation proxy, your only option is to split logic across multiple contracts with cross-contract calls -- losing the shared storage advantage.

### Problem 2: Monolithic Upgrades

When you upgrade a Transparent or UUPS proxy, you replace the ENTIRE implementation. Even if you only changed one function, users must trust the new implementation with ALL functions. There's no way to upgrade just the `swap()` function while leaving `addLiquidity()` untouched.

### Problem 3: No Modular Architecture

Large protocols have distinct concerns: governance, token management, staking, rewards, access control. With a single implementation, all these concerns are tangled in one contract. Adding a feature means modifying the monolith.

### The Diamond Solution

The Diamond Standard (EIP-2535, authored by Nick Mudge) solves all three problems with one insight:

**Instead of one proxy pointing to one implementation, have one proxy that routes different function selectors to different implementation contracts (facets).**

```
Traditional Proxy:
  All selectors -> ONE implementation

Diamond Proxy:
  transfer()      -> TokenFacet
  stake()         -> StakingFacet
  vote()          -> GovernanceFacet
  addLiquidity()  -> LiquidityFacet
  diamondCut()    -> DiamondCutFacet
```

Each facet can be independently added, replaced, or removed. The Diamond has no size limit (each facet has its own 24KB budget). Upgrades are surgical -- change only what needs changing.

---

## The Mental Model

A diamond (the gemstone) has many **facets** -- flat surfaces cut at different angles. Each facet reflects light differently, but they're all part of the same stone.

Similarly, a Diamond (the smart contract) has many **facets** -- implementation contracts that handle different functions. Each facet handles different calls, but they all share the same storage (the Diamond's storage). A jeweler (the admin) can **cut** the diamond -- adding, reshaping, or removing facets.

To inspect a diamond, you use a **loupe** -- a magnifying glass. The Diamond Standard includes a loupe interface that lets anyone inspect which facets exist and which functions they handle.

---

## Part 1: Core Terminology

| Term | What It Is | Analogy |
|------|-----------|---------|
| **Diamond** | The proxy contract. Has a fallback that routes calls to facets. | The gemstone itself |
| **Facet** | An implementation contract. Contains functions that the Diamond delegates to. | One flat surface of the gem |
| **Diamond Cut** | The operation of adding, replacing, or removing facets. | Reshaping the gemstone |
| **Diamond Loupe** | An interface for inspecting which facets and selectors exist. | The magnifying glass |
| **Diamond Storage** | A pattern for storing state at keccak256-hashed positions to prevent collisions between facets. | The internal structure of the gem |
| **Function Selector** | The 4-byte identifier that determines which facet handles a call. | An address label on the gem's surface |

---

## Part 2: How a Diamond Routes Calls

When a user calls a function on the Diamond:

```
1. User calls Diamond.transfer(to, amount)
2. Diamond has no transfer() function -> fallback() triggers
3. Fallback extracts msg.sig (the selector for transfer(address,uint256))
4. Fallback looks up: selectorToFacet[msg.sig] -> TokenFacet address
5. Fallback delegatecalls to TokenFacet with the full calldata
6. TokenFacet.transfer() executes using the Diamond's storage
7. Return data is forwarded back to the user

The user never knows they're talking to a Diamond.
From their perspective, it's just a contract at an address.
```

### The Selector-to-Facet Mapping

This is the heart of the Diamond. It's a mapping that the Diamond maintains:

```
bytes4 selector    ->    address facet
────────────────         ──────────────
0xa9059cbb (transfer)    0xTokenFacet
0x70a08231 (balanceOf)   0xTokenFacet
0xa694fc3a (stake)       0xStakingFacet
0x2e1a7d4d (withdraw)    0xStakingFacet
0x7a0ed627 (diamondCut)  0xDiamondCutFacet
0x52ef6b2c (facetAddresses) 0xDiamondLoupeFacet
```

This mapping lives in the Diamond's storage (at the Diamond Storage position). When the Diamond is "cut," selectors are added to, updated in, or removed from this mapping.

---

## Part 3: The Diamond Cut Operation

The `diamondCut` function is how you modify a Diamond. It takes an array of `FacetCut` structs:

```solidity
// From contracts/interfaces/IDiamondCut.sol

enum FacetCutAction { Add, Replace, Remove }

struct FacetCut {
    address facetAddress;      // The facet to add/replace/remove
    FacetCutAction action;     // What to do
    bytes4[] functionSelectors; // Which selectors to affect
}

function diamondCut(
    FacetCut[] calldata _diamondCut,
    address _init,              // Optional: address to delegatecall for initialization
    bytes calldata _calldata    // Optional: data for the init call
) external;
```

### The Three Actions

**Add:** Register new selectors pointing to a facet. Reverts if any selector already exists.

```solidity
// Add transfer and balanceOf pointing to TokenFacet
FacetCut({
    facetAddress: address(tokenFacet),
    action: FacetCutAction.Add,
    functionSelectors: [transfer.selector, balanceOf.selector]
})
```

**Replace:** Change which facet handles existing selectors. The old facet's code is no longer called.

```solidity
// Replace the transfer implementation with a new facet
FacetCut({
    facetAddress: address(newTokenFacet),
    action: FacetCutAction.Replace,
    functionSelectors: [transfer.selector]
})
```

**Remove:** Delete selectors from the Diamond. Calls to removed selectors will revert.

```solidity
// Remove the stake function entirely
FacetCut({
    facetAddress: address(0),  // Must be address(0) for Remove
    action: FacetCutAction.Remove,
    functionSelectors: [stake.selector]
})
```

### Atomic Multi-Facet Operations

A single `diamondCut` call can do multiple operations at once:

```solidity
FacetCut[] memory cuts = new FacetCut[](3);

// Add new facet
cuts[0] = FacetCut({
    facetAddress: address(newFacet),
    action: FacetCutAction.Add,
    functionSelectors: newSelectors
});

// Replace existing facet
cuts[1] = FacetCut({
    facetAddress: address(upgradedFacet),
    action: FacetCutAction.Replace,
    functionSelectors: upgradedSelectors
});

// Remove deprecated functions
cuts[2] = FacetCut({
    facetAddress: address(0),
    action: FacetCutAction.Remove,
    functionSelectors: deprecatedSelectors
});

// All three operations happen atomically
IDiamondCut(diamond).diamondCut(cuts, initAddress, initCalldata);
```

**The Thinking Process:** Atomicity is crucial. Imagine you're replacing a token facet that has a critical security fix. You want to remove the old selectors AND add the new ones in a single transaction. If they were separate transactions, there would be a window where the functions don't exist (between remove and add) or where old and new coexist (between add and remove). The atomic `diamondCut` eliminates this risk.

### The Init Function

The optional `_init` and `_calldata` parameters allow you to execute initialization code during a cut:

```solidity
// During the cut, delegatecall DiamondInit.init() to set up state
diamondCut(cuts, address(diamondInit), abi.encodeCall(DiamondInit.init, ()));
```

This is used for:
- Setting up initial state when deploying a Diamond
- Migrating data when upgrading facets
- Registering ERC-165 interface support
- Any one-time setup that needs to happen atomically with the cut

In this repository, `DiamondInit.sol` registers ERC-165 support for IDiamondCut, IDiamondLoupe, IERC165, and IERC173.

---

## Part 4: Diamond Storage -- Solving the Multi-Facet Storage Problem

With single-implementation proxies, storage layout matching is straightforward: one proxy, one implementation, keep them in sync. But with Diamonds, MULTIPLE facets share ONE storage space. How do you prevent facets from stepping on each other's storage?

### The Problem

```solidity
// FacetA thinks slot 0 is "totalSupply"
contract FacetA {
    uint256 public totalSupply;  // Slot 0
}

// FacetB thinks slot 0 is "owner"
contract FacetB {
    address public owner;  // Slot 0
}

// Both run via delegatecall against the Diamond's storage.
// Slot 0 in the Diamond is shared -- FacetA and FacetB will corrupt each other!
```

### The Solution: Namespaced Storage

Each facet (or group of related facets) stores its state at a unique position determined by a keccak256 hash:

```solidity
// FacetA stores its data at keccak256("facetA.storage")
library FacetAStorage {
    bytes32 constant POSITION = keccak256("facetA.storage");

    struct State {
        uint256 totalSupply;
        mapping(address => uint256) balances;
    }

    function getState() internal pure returns (State storage s) {
        bytes32 position = POSITION;
        assembly {
            s.slot := position
        }
    }
}

// FacetB stores its data at keccak256("facetB.storage")
library FacetBStorage {
    bytes32 constant POSITION = keccak256("facetB.storage");

    struct State {
        address owner;
        bool paused;
    }

    function getState() internal pure returns (State storage s) {
        bytes32 position = POSITION;
        assembly {
            s.slot := position
        }
    }
}
```

Since `keccak256("facetA.storage")` and `keccak256("facetB.storage")` produce completely different positions in the 2^256 storage space, their data can never collide.

### How This Repository Implements It

In `LibDiamond.sol` (lines 24-25):

```solidity
bytes32 constant DIAMOND_STORAGE_POSITION =
    keccak256("diamond.standard.diamond.storage");
```

And the accessor (lines 52-61):

```solidity
function diamondStorage()
    internal
    pure
    returns (DiamondStorage storage ds)
{
    bytes32 position = DIAMOND_STORAGE_POSITION;
    assembly {
        ds.slot := position
    }
}
```

The `DiamondStorage` struct holds the selector mappings, facet addresses, supported interfaces, and the owner. All of this data lives at the hashed position, far from slot 0 where user facets might store data.

---

## Part 5: The Diamond Loupe -- On-Chain Introspection

EIP-2535 requires every Diamond to implement the Loupe interface, providing on-chain introspection:

```solidity
// From contracts/interfaces/IDiamondLoupe.sol

interface IDiamondLoupe {
    struct Facet {
        address facetAddress;
        bytes4[] functionSelectors;
    }

    /// @notice Gets all facet addresses and their selectors
    function facets() external view returns (Facet[] memory);

    /// @notice Gets all selectors for a specific facet
    function facetFunctionSelectors(address _facet)
        external view returns (bytes4[] memory);

    /// @notice Gets all facet addresses
    function facetAddresses() external view returns (address[] memory);

    /// @notice Gets the facet that handles a specific selector
    function facetAddress(bytes4 _functionSelector)
        external view returns (address);
}
```

### Why On-Chain Introspection Matters

1. **Transparency:** Anyone can verify which facets are installed and which functions they handle. No need to trust the protocol team's documentation.

2. **Tooling:** Block explorers, auditing tools, and frontend apps can programmatically discover a Diamond's interface.

3. **Composability:** Other contracts can query a Diamond's capabilities before interacting with it.

4. **Upgrade verification:** After a `diamondCut`, anyone can call the Loupe to verify the changes were applied correctly.

```solidity
// Example: Verify that a Diamond supports a specific function
address facet = IDiamondLoupe(diamond).facetAddress(bytes4(keccak256("transfer(address,uint256)")));
require(facet != address(0), "Diamond doesn't support transfer");
```

---

## Part 6: Immutable Functions

Functions defined directly on the Diamond contract (not on a facet) are **immutable** -- they cannot be removed or replaced via `diamondCut`.

From `Diamond.sol` (line 62):

```solidity
function example() public pure returns (string memory) {
    return "THIS IS AN EXAMPLE OF AN IMMUTABLE FUNCTION";
}
```

This function is part of the Diamond's own bytecode, not a facet. When someone calls `example()`, the EVM matches the selector against the Diamond's own functions BEFORE hitting the fallback. Since it matches, it executes directly -- no delegatecall, no facet lookup.

The `LibDiamond.removeFunction()` (line 239) protects against accidentally "removing" immutable functions:

```solidity
if (_facetAddress == address(this)) revert ImmutableFunction(_selector);
```

If a selector's registered facet is `address(this)` (the Diamond itself), it means the function is defined on the Diamond and cannot be removed through the cut mechanism.

**Use cases for immutable functions:**
- Emergency functions that must ALWAYS be available
- Critical admin functions that should survive any facet change
- Functions that form the Diamond's identity (like version reporting)

---

## Part 7: Architecture Diagram

```
                            +------------------+
                            |     User/DApp    |
                            +--------+---------+
                                     |
                                     | Calls transfer(), stake(), etc.
                                     |
                            +--------v---------+
                            |     Diamond      |
                            |  (Proxy Contract)|
                            |                  |
                            |  fallback() {    |
                            |    lookup msg.sig|
                            |    delegatecall  |
                            |  }               |
                            |                  |
                            |  Diamond Storage:|
                            |  - selector map  |
                            |  - facet list    |
                            |  - owner         |
                            |  - interfaces    |
                            |                  |
                            |  User State:     |
                            |  - balances      |
                            |  - stakes        |
                            |  - votes         |
                            +----+---+---+-----+
                                 |   |   |
                    delegatecall |   |   | delegatecall
                                 |   |   |
              +------------------+   |   +------------------+
              |                      |                      |
     +--------v--------+   +--------v--------+   +---------v-------+
     |   TokenFacet    |   |  StakingFacet   |   |  DiamondCut     |
     |                 |   |                 |   |  Facet          |
     | transfer()      |   | stake()         |   |                 |
     | balanceOf()     |   | withdraw()      |   | diamondCut()    |
     | approve()       |   | getStake()      |   |                 |
     +-----------------+   +-----------------+   +-----------------+
              |                      |                      |
              |   All facets read/write the Diamond's storage via
              |   Diamond Storage pattern (keccak256 namespaced)
              |
     +--------v--------+   +------------------+
     | DiamondLoupe     |   |  OwnershipFacet  |
     | Facet           |   |                  |
     |                 |   | owner()          |
     | facets()        |   | transferOwner()  |
     | facetAddress()  |   +------------------+
     | facetAddresses()|
     | facetSelectors()|
     | supportsIface() |
     +-----------------+
```

---

## Part 8: Comparing Diamond to Other Proxy Patterns

| Feature | Transparent | UUPS | Minimal Proxy | Diamond |
|---------|-------------|------|---------------|---------|
| Implementations | 1 | 1 | 1 (immutable) | Many (facets) |
| Upgradeable | Yes | Yes | No | Yes (per-facet) |
| Max contract size | 24KB | 24KB | 24KB | **Unlimited** (per facet) |
| Surgical upgrades | No (full replace) | No (full replace) | N/A | **Yes** (per function) |
| On-chain introspection | No | No | No | **Yes** (Loupe) |
| Deploy cost | Medium | Low | Very Low | Higher |
| Per-call overhead | ~4200 gas | ~2100 gas | ~2600 gas | ~2600 gas |
| Complexity | Low | Low | Very Low | Higher |
| Shared storage | Proxy ↔ Impl | Proxy ↔ Impl | Clone ↔ Impl | Diamond ↔ All Facets |

### When to Choose Diamond

- Protocol exceeds 24KB contract size limit
- Need to upgrade individual functions without replacing everything
- Want on-chain discoverability of contract interface
- Building a modular system where concerns are clearly separated
- Need atomic multi-facet upgrades
- Want to evolve the protocol incrementally

---

## Part 9: The ERC-165 Connection

ERC-165 is a standard for advertising which interfaces a contract supports:

```solidity
interface IERC165 {
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}
```

The Diamond maintains a mapping of supported interface IDs in its storage:

```solidity
// In DiamondStorage struct:
mapping(bytes4 => bool) supportedInterfaces;
```

During initialization (`DiamondInit.sol`), the Diamond registers support for its core interfaces:

```solidity
ds.supportedInterfaces[type(IERC165).interfaceId] = true;
ds.supportedInterfaces[type(IDiamondCut).interfaceId] = true;
ds.supportedInterfaces[type(IDiamondLoupe).interfaceId] = true;
ds.supportedInterfaces[type(IERC173).interfaceId] = true;
```

The `DiamondLoupeFacet.supportsInterface()` reads from this mapping:

```solidity
function supportsInterface(bytes4 _interfaceId) external view returns (bool) {
    LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
    return ds.supportedInterfaces[_interfaceId];
}
```

This allows other contracts and tools to query: "Does this Diamond support ERC-20?" or "Does it support governance?"

---

## Common Mistakes / Pitfalls

1. **Storage collisions between facets.** Each facet MUST use Diamond Storage (namespaced) to avoid overwriting another facet's data. Never use sequential storage layout (slot 0, 1, 2) in facets.

2. **Removing the DiamondCutFacet without a replacement.** If the `diamondCut` selector is removed and not replaced, the Diamond is permanently bricked -- no more upgrades possible. This is the Diamond equivalent of the UUPS bricking problem.

3. **Selector collisions between facets.** Two functions on different facets with the same 4-byte selector cannot coexist. The Diamond enforces this at the `diamondCut` level.

4. **Forgetting to register ERC-165 interfaces.** If you add facets that implement standard interfaces (ERC-20, ERC-721), remember to update `supportedInterfaces`.

5. **Not using the Loupe for verification.** After any `diamondCut`, call the Loupe functions to verify the cut was applied correctly.

6. **Assuming facet order matters.** The Diamond routes by selector, not by facet order. The order in `facetAddresses` is for management only.

---

## Key Takeaways

1. A Diamond is a proxy that routes function selectors to multiple implementation contracts (facets), solving the 24KB limit, enabling surgical upgrades, and providing on-chain introspection.

2. The `diamondCut` function atomically adds, replaces, or removes selectors and their associated facets. An optional init function can be called during the cut.

3. Diamond Storage uses `keccak256("namespace")` to give each facet its own isolated storage space, preventing cross-facet collisions.

4. The Diamond Loupe provides on-chain introspection -- anyone can query which facets exist and which functions they handle.

5. Immutable functions (defined directly on the Diamond) cannot be removed or replaced via `diamondCut`.

6. The Diamond's bidirectional mapping (selector -> facet, facet -> selectors) enables efficient routing and management.

---

## What's Next

In [Chapter 09](./09-diamond-implementation-walkthrough.md), we'll walk through every line of code in this repository -- the Diamond contract, LibDiamond library, all facets, interfaces, initialization, and deployment scripts. You'll see exactly how the concepts from this chapter are implemented in production Solidity.
