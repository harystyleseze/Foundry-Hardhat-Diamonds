# 09 - Diamond Implementation Deep Dive -- Walking Through This Codebase

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 08 - Diamond Standard Concepts](./08-diamond-standard-concepts.md)
> **Goal:** Understand every line of code in this repository's Diamond implementation

---

## Why This Chapter Exists

Chapter 08 gave you the concepts. This chapter connects those concepts to real code. We'll walk through every file in this repository, explaining not just WHAT the code does, but WHY each design decision was made. By the end, you'll be able to read any Diamond implementation and understand its architecture.

---

## Part 1: The Interfaces Layer

Interfaces define the CONTRACT -- the formal agreement between the Diamond and the outside world. They contain no logic, only function signatures and data structures.

### 1.1 IDiamondCut.sol -- The Upgrade Interface

**File:** `contracts/interfaces/IDiamondCut.sol`

```solidity
interface IDiamondCut {
    enum FacetCutAction {Add, Replace, Remove}
    // Add=0, Replace=1, Remove=2

    struct FacetCut {
        address facetAddress;
        FacetCutAction action;
        bytes4[] functionSelectors;
    }

    function diamondCut(
        FacetCut[] calldata _diamondCut,
        address _init,
        bytes calldata _calldata
    ) external;

    event DiamondCut(FacetCut[] _diamondCut, address _init, bytes _calldata);
}
```

**Design Decisions:**

- **`FacetCutAction` as an enum:** Using an enum (not uint8 or string) gives compile-time type safety. You can't accidentally pass `3` as an action.

- **`bytes4[]` for selectors:** Each selector is exactly 4 bytes. Using an array allows batch operations -- add 10 functions from one facet in a single cut entry.

- **`_init` and `_calldata` parameters:** These are optional (pass `address(0)` and `""` to skip). They enable atomic initialization during cuts -- critical for migrations where state must be updated alongside code changes.

- **`calldata` vs `memory`:** External functions use `calldata` for arrays and bytes because it's cheaper (no copy to memory needed). Internal functions use `memory` because they may need to modify the data.

### 1.2 IDiamondLoupe.sol -- The Inspection Interface

**File:** `contracts/interfaces/IDiamondLoupe.sol`

```solidity
interface IDiamondLoupe {
    struct Facet {
        address facetAddress;
        bytes4[] functionSelectors;
    }

    function facets() external view returns (Facet[] memory facets_);
    function facetFunctionSelectors(address _facet) external view returns (bytes4[] memory);
    function facetAddresses() external view returns (address[] memory);
    function facetAddress(bytes4 _functionSelector) external view returns (address);
}
```

**Why four separate functions?**

- `facets()`: Full dump -- expensive but complete. Used by tools that need everything.
- `facetFunctionSelectors(address)`: "What functions does this facet handle?" Used for verification.
- `facetAddresses()`: "Which facets are installed?" Cheapest overview query.
- `facetAddress(bytes4)`: "Who handles this specific function?" Used for debugging and routing checks.

Each serves a different use case. A block explorer might call `facets()` once and cache it. A contract making a runtime check would call `facetAddress(selector)` for a single O(1) lookup.

### 1.3 IERC165.sol and IERC173.sol -- Standard Interfaces

**IERC165** (`contracts/interfaces/IERC165.sol`):

```solidity
interface IERC165 {
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}
```

Standard interface discovery. The Diamond advertises which interfaces it supports (IDiamondCut, IDiamondLoupe, IERC165, IERC173).

**IERC173** (`contracts/interfaces/IERC173.sol`):

```solidity
/// @title ERC-173 Contract Ownership Standard
///  Note: the ERC-165 identifier for this interface is 0x7f5828d0
interface IERC173 {
    function owner() external view returns (address owner_);
    function transferOwnership(address _newOwner) external;
}
```

Standard ownership interface. The Diamond uses this for access control on `diamondCut` operations.

---

## Part 2: LibDiamond.sol -- The Core Engine

**File:** `contracts/libraries/LibDiamond.sol`

This is the most important file in the repository. It contains ALL the Diamond's internal logic: storage management, facet operations, ownership, and initialization. Every facet delegates to this library for Diamond-specific operations.

### 2.1 Custom Errors (Lines 11-23)

```solidity
error InValidFacetCutAction();
error NotDiamondOwner();
error NoSelectorsInFacet();
error NoZeroAddress();
error SelectorExists(bytes4 selector);
error SameSelectorReplacement(bytes4 selector);
error MustBeZeroAddress();
error NoCode();
error NonExistentSelector(bytes4 selector);
error ImmutableFunction(bytes4 selector);
error NonEmptyCalldata();
error EmptyCalldata();
error InitCallFailed();
```

**Why custom errors over `require` with strings?**

```solidity
// Old style: costs more gas because the string is stored in bytecode
require(msg.sender == owner, "Not the diamond owner");

// Custom error: cheaper -- error signature is 4 bytes, parameter is ABI-encoded
if (msg.sender != owner) revert NotDiamondOwner();
```

Custom errors:
- Save ~200 gas per revert (no string storage/return overhead)
- Are ABI-encoded, so they can carry structured data (`SelectorExists(bytes4 selector)` tells you WHICH selector)
- Are easier to catch and decode programmatically
- Take less bytecode space

### 2.2 The Storage Position (Lines 24-25)

```solidity
bytes32 constant DIAMOND_STORAGE_POSITION =
    keccak256("diamond.standard.diamond.storage");
```

This hash determines WHERE in the 2^256 storage space all Diamond metadata lives. As explained in Chapter 04, using a hash guarantees no collision with sequential Solidity slots or other hashed positions.

**Why `constant`?** Constants are inlined at compile time -- no SLOAD needed. The compiler replaces `DIAMOND_STORAGE_POSITION` with its literal value everywhere it's used. This saves 2100 gas per access compared to a storage variable.

### 2.3 The Three Structs -- Bidirectional Mapping Architecture (Lines 27-50)

This is the most elegant part of the Diamond implementation. Three structs create a bidirectional, position-tracked mapping:

```solidity
struct FacetAddressAndPosition {
    address facetAddress;
    uint96 functionSelectorPosition;
}
```

**Purpose:** For any selector, quickly find (a) which facet handles it and (b) where it sits in that facet's selector array.

**Why `uint96`?** An address is 20 bytes (160 bits). A uint96 is 12 bytes (96 bits). Together: 20 + 12 = 32 bytes = exactly one storage slot. This is **tight packing** -- the address and position share a single slot, saving 2100 gas per read compared to using two slots.

```solidity
struct FacetFunctionSelectors {
    bytes4[] functionSelectors;
    uint256 facetAddressPosition;
}
```

**Purpose:** For any facet address, quickly find (a) all selectors it handles and (b) where it sits in the `facetAddresses` array.

**Why track `facetAddressPosition`?** For efficient removal. When removing a facet from the `facetAddresses` array, you need to know its index. Storing it avoids a linear search.

```solidity
struct DiamondStorage {
    mapping(bytes4 => FacetAddressAndPosition) selectorToFacetAndPosition;
    mapping(address => FacetFunctionSelectors) facetFunctionSelectors;
    address[] facetAddresses;
    mapping(bytes4 => bool) supportedInterfaces;
    address contractOwner;
}
```

**The Bidirectional Design:**

```
                selectorToFacetAndPosition
    selector ──────────────────────────────> (facetAddress, positionInFacetSelectors)
                                                    |
                                                    v
                facetFunctionSelectors
    facetAddr ─────────────────────────────> (bytes4[] selectors, positionInFacetAddresses)
                                                                        |
                                                                        v
                facetAddresses
                ────────────────────────────> [addr0, addr1, addr2, ...]
```

This design supports:
- O(1) selector-to-facet lookup (for call routing)
- O(1) facet-to-selectors lookup (for Loupe queries)
- O(1) removal of selectors (swap-and-pop with tracked positions)
- O(1) removal of facets from the address array (swap-and-pop)

### 2.4 The diamondStorage() Function (Lines 52-61)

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

**Why `pure`?** This function doesn't actually read storage -- it just computes a storage pointer. The `pure` modifier is technically correct because the function only uses its inputs (none) and constants. The actual storage read happens when the caller accesses `ds.someField`.

**The Assembly Trick:** `ds.slot := position` tells the Solidity compiler: "This storage reference points to slot `position`, not slot 0." All subsequent field accesses on `ds` are offset from this position.

### 2.5 Ownership Management (Lines 63-82)

```solidity
event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

function setContractOwner(address _newOwner) internal {
    DiamondStorage storage ds = diamondStorage();
    address previousOwner = ds.contractOwner;
    ds.contractOwner = _newOwner;
    emit OwnershipTransferred(previousOwner, _newOwner);
}

function contractOwner() internal view returns (address contractOwner_) {
    contractOwner_ = diamondStorage().contractOwner;
}

function enforceIsContractOwner() internal view {
    if (msg.sender != diamondStorage().contractOwner)
        revert NotDiamondOwner();
}
```

**Why `internal` not `external`?** These are library functions called by facets, not directly by users. The `OwnershipFacet` wraps them as external functions. The library provides the logic; the facet provides the interface.

**Why `enforceIsContractOwner()` instead of a modifier?** Libraries can't define modifiers. A function that reverts on failure serves the same purpose:

```solidity
// In DiamondCutFacet:
function diamondCut(...) external override {
    LibDiamond.enforceIsContractOwner();  // Reverts if not owner
    LibDiamond.diamondCut(...);
}
```

### 2.6 The diamondCut() Internal Function (Lines 91-123)

```solidity
function diamondCut(
    IDiamondCut.FacetCut[] memory _diamondCut,
    address _init,
    bytes memory _calldata
) internal {
    for (uint256 facetIndex; facetIndex < _diamondCut.length; facetIndex++) {
        IDiamondCut.FacetCutAction action = _diamondCut[facetIndex].action;
        if (action == IDiamondCut.FacetCutAction.Add) {
            addFunctions(
                _diamondCut[facetIndex].facetAddress,
                _diamondCut[facetIndex].functionSelectors
            );
        } else if (action == IDiamondCut.FacetCutAction.Replace) {
            replaceFunctions(
                _diamondCut[facetIndex].facetAddress,
                _diamondCut[facetIndex].functionSelectors
            );
        } else if (action == IDiamondCut.FacetCutAction.Remove) {
            removeFunctions(
                _diamondCut[facetIndex].facetAddress,
                _diamondCut[facetIndex].functionSelectors
            );
        } else {
            revert InValidFacetCutAction();
        }
    }
    emit DiamondCut(_diamondCut, _init, _calldata);
    initializeDiamondCut(_init, _calldata);
}
```

**The Flow:**
1. Loop through each `FacetCut` in the array
2. Dispatch to the appropriate handler based on the action
3. After ALL cuts are processed, emit the event
4. Execute the optional init function

**Why emit AFTER all cuts, not during?** The event captures the entire batch operation. This makes it easier for off-chain indexers to reconstruct the state -- one event per `diamondCut` call, not one per facet change.

**Why init AFTER all cuts?** The init function might reference selectors that were just added. If init ran before the cuts, those selectors wouldn't exist yet.

### 2.7 addFunctions() (Lines 125-152)

```solidity
function addFunctions(
    address _facetAddress,
    bytes4[] memory _functionSelectors
) internal {
    if (_functionSelectors.length <= 0) revert NoSelectorsInFacet();
    DiamondStorage storage ds = diamondStorage();
    if (_facetAddress == address(0)) revert NoZeroAddress();
    uint96 selectorPosition = uint96(
        ds.facetFunctionSelectors[_facetAddress].functionSelectors.length
    );
    if (selectorPosition == 0) {
        addFacet(ds, _facetAddress);
    }
    for (uint256 selectorIndex; selectorIndex < _functionSelectors.length; selectorIndex++) {
        bytes4 selector = _functionSelectors[selectorIndex];
        address oldFacetAddress = ds.selectorToFacetAndPosition[selector].facetAddress;
        if (oldFacetAddress != address(0)) revert SelectorExists(selector);
        addFunction(ds, selector, selectorPosition, _facetAddress);
        selectorPosition++;
    }
}
```

**Step by step:**
1. **Validation:** Must have at least one selector. Facet address can't be zero.
2. **Check if facet is new:** If `selectorPosition == 0`, this facet hasn't been registered yet. Call `addFacet()` to add it to the `facetAddresses` array.
3. **Loop through selectors:** For each selector, verify it doesn't already exist (revert if it does), then register it via `addFunction()`.
4. **Track position:** `selectorPosition` increments as selectors are added. This position is stored in `FacetAddressAndPosition` for efficient removal later.

### 2.8 replaceFunctions() (Lines 154-183)

```solidity
function replaceFunctions(
    address _facetAddress,
    bytes4[] memory _functionSelectors
) internal {
    if (_functionSelectors.length <= 0) revert NoSelectorsInFacet();
    DiamondStorage storage ds = diamondStorage();
    if (_facetAddress == address(0)) revert NoZeroAddress();
    uint96 selectorPosition = uint96(
        ds.facetFunctionSelectors[_facetAddress].functionSelectors.length
    );
    if (selectorPosition == 0) {
        addFacet(ds, _facetAddress);
    }
    for (uint256 selectorIndex; selectorIndex < _functionSelectors.length; selectorIndex++) {
        bytes4 selector = _functionSelectors[selectorIndex];
        address oldFacetAddress = ds.selectorToFacetAndPosition[selector].facetAddress;
        if (oldFacetAddress == _facetAddress) revert SameSelectorReplacement(selector);
        removeFunction(ds, oldFacetAddress, selector);
        addFunction(ds, selector, selectorPosition, _facetAddress);
        selectorPosition++;
    }
}
```

**The Replace Strategy:** Remove the old mapping, then add the new one. This is a clean `remove + add` rather than an in-place update, ensuring all bidirectional mappings stay consistent.

**Why check `oldFacetAddress == _facetAddress`?** Replacing a selector with the same facet is a no-op that wastes gas. The error prevents this mistake.

### 2.9 removeFunctions() (Lines 185-204)

```solidity
function removeFunctions(
    address _facetAddress,
    bytes4[] memory _functionSelectors
) internal {
    if (_functionSelectors.length <= 0) revert NoSelectorsInFacet();
    DiamondStorage storage ds = diamondStorage();
    if (_facetAddress != address(0)) revert MustBeZeroAddress();
    for (uint256 selectorIndex; selectorIndex < _functionSelectors.length; selectorIndex++) {
        bytes4 selector = _functionSelectors[selectorIndex];
        address oldFacetAddress = ds.selectorToFacetAndPosition[selector].facetAddress;
        removeFunction(ds, oldFacetAddress, selector);
    }
}
```

**Why must facetAddress be address(0)?** This is a convention. For Remove actions, you're removing selectors regardless of which facet they belong to. Passing `address(0)` signals "I don't care about the facet, just remove these selectors." The actual facet address is looked up from storage.

### 2.10 The addFacet() and addFunction() Helpers (Lines 206-230)

```solidity
function addFacet(DiamondStorage storage ds, address _facetAddress) internal {
    enforceHasContractCode(_facetAddress);
    ds.facetFunctionSelectors[_facetAddress].facetAddressPosition = ds.facetAddresses.length;
    ds.facetAddresses.push(_facetAddress);
}
```

**addFacet:** Called when a new facet is being registered for the first time. It:
1. Verifies the facet has code (not an EOA)
2. Records the facet's position in the `facetAddresses` array
3. Pushes the address to the array

```solidity
function addFunction(
    DiamondStorage storage ds,
    bytes4 _selector,
    uint96 _selectorPosition,
    address _facetAddress
) internal {
    ds.selectorToFacetAndPosition[_selector].functionSelectorPosition = _selectorPosition;
    ds.facetFunctionSelectors[_facetAddress].functionSelectors.push(_selector);
    ds.selectorToFacetAndPosition[_selector].facetAddress = _facetAddress;
}
```

**addFunction:** Registers a selector in both directions:
1. Sets the selector's position in the facet's selector array
2. Pushes the selector to the facet's selector array
3. Points the selector to the facet address

### 2.11 The removeFunction() -- Swap-and-Pop Algorithm (Lines 232-285)

This is the most technically interesting function in the library:

```solidity
function removeFunction(
    DiamondStorage storage ds,
    address _facetAddress,
    bytes4 _selector
) internal {
    // Guard: can't remove a non-existent selector
    if (_facetAddress == address(0)) revert NonExistentSelector(_selector);

    // Guard: can't remove an immutable function (defined on the Diamond itself)
    if (_facetAddress == address(this)) revert ImmutableFunction(_selector);

    // Get the position of this selector in its facet's selector array
    uint256 selectorPosition = ds
        .selectorToFacetAndPosition[_selector]
        .functionSelectorPosition;

    // Get the position of the LAST selector in the array
    uint256 lastSelectorPosition = ds
        .facetFunctionSelectors[_facetAddress]
        .functionSelectors
        .length - 1;

    // SWAP: If this isn't the last element, move the last element to this position
    if (selectorPosition != lastSelectorPosition) {
        bytes4 lastSelector = ds
            .facetFunctionSelectors[_facetAddress]
            .functionSelectors[lastSelectorPosition];

        // Overwrite the removed selector with the last selector
        ds.facetFunctionSelectors[_facetAddress]
            .functionSelectors[selectorPosition] = lastSelector;

        // Update the moved selector's recorded position
        ds.selectorToFacetAndPosition[lastSelector]
            .functionSelectorPosition = uint96(selectorPosition);
    }

    // POP: Remove the last element
    ds.facetFunctionSelectors[_facetAddress].functionSelectors.pop();

    // Clean up the removed selector's mapping entry
    delete ds.selectorToFacetAndPosition[_selector];

    // If this facet has no more selectors, remove the facet from facetAddresses
    if (lastSelectorPosition == 0) {
        uint256 lastFacetAddressPosition = ds.facetAddresses.length - 1;
        uint256 facetAddressPosition = ds
            .facetFunctionSelectors[_facetAddress]
            .facetAddressPosition;

        // SWAP: Move last facet to this position
        if (facetAddressPosition != lastFacetAddressPosition) {
            address lastFacetAddress = ds.facetAddresses[lastFacetAddressPosition];
            ds.facetAddresses[facetAddressPosition] = lastFacetAddress;
            ds.facetFunctionSelectors[lastFacetAddress]
                .facetAddressPosition = facetAddressPosition;
        }

        // POP: Remove the last facet
        ds.facetAddresses.pop();
        delete ds.facetFunctionSelectors[_facetAddress].facetAddressPosition;
    }
}
```

**The Swap-and-Pop Pattern Explained:**

Solidity arrays support `pop()` (remove last element) but not arbitrary-index removal. To remove an element at index `i`:

```
Before: [A, B, C, D, E]  -- remove C (index 2)
Step 1: [A, B, E, D, E]  -- copy last element (E) to index 2
Step 2: [A, B, E, D]     -- pop the last element
After:  [A, B, E, D]     -- C is gone, order changed but that's OK
```

This is O(1) instead of O(n) (shifting all elements). The trade-off: element order is not preserved. For the Diamond, order doesn't matter -- only the selector-to-facet mapping matters.

**The Two-Level Swap-and-Pop:**
1. First level: Remove selector from facet's selector array
2. Second level: If facet has no more selectors, remove facet from `facetAddresses` array

Both use swap-and-pop with position tracking.

### 2.12 initializeDiamondCut() (Lines 287-308)

```solidity
function initializeDiamondCut(address _init, bytes memory _calldata) internal {
    if (_init == address(0)) {
        if (_calldata.length > 0) revert NonEmptyCalldata();
    } else {
        if (_calldata.length == 0) revert EmptyCalldata();
        if (_init != address(this)) {
            enforceHasContractCode(_init);
        }
        (bool success, bytes memory error) = _init.delegatecall(_calldata);
        if (!success) {
            if (error.length > 0) {
                revert(string(error));
            } else {
                revert InitCallFailed();
            }
        }
    }
}
```

**The Validation Matrix:**
- `_init == address(0)` AND `_calldata.length == 0`: OK, no init (skip)
- `_init == address(0)` AND `_calldata.length > 0`: Error! Calldata with no target
- `_init != address(0)` AND `_calldata.length == 0`: Error! Target with no calldata
- `_init != address(0)` AND `_calldata.length > 0`: Execute init

**Why `_init != address(this)`?** If the init target is the Diamond itself, we don't need to check for code -- we know the Diamond has code (we're executing inside it).

**Error Bubbling:** If the delegatecall fails, we check if there's an error message. If yes, forward it. If no, use the generic `InitCallFailed` error.

### 2.13 enforceHasContractCode() (Lines 310-316)

```solidity
function enforceHasContractCode(address _contract) internal view {
    uint256 contractSize;
    assembly {
        contractSize := extcodesize(_contract)
    }
    if (contractSize <= 0) revert NoCode();
}
```

Covered in Chapter 04. Prevents registering EOAs as facets (delegatecall to EOA silently succeeds).

---

## Part 3: Diamond.sol -- The Proxy Itself

**File:** `contracts/Diamond.sol`

```solidity
contract Diamond {
    constructor(address _contractOwner, address _diamondCutFacet) payable {
        LibDiamond.setContractOwner(_contractOwner);

        IDiamondCut.FacetCut[] memory cut = new IDiamondCut.FacetCut[](1);
        bytes4[] memory functionSelectors = new bytes4[](1);
        functionSelectors[0] = IDiamondCut.diamondCut.selector;
        cut[0] = IDiamondCut.FacetCut({
            facetAddress: _diamondCutFacet,
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: functionSelectors
        });
        LibDiamond.diamondCut(cut, address(0), "");
    }
```

**The Constructor's Job:**
1. Set the contract owner
2. Register the `diamondCut` selector pointing to the DiamondCutFacet

**Why register DiamondCutFacet in the constructor?** This is the bootstrapping problem. You need `diamondCut` to add facets, but `diamondCut` itself is a facet function. The constructor solves this chicken-and-egg problem by registering it directly.

**Why only `diamondCut` and not all facets?** To keep the constructor minimal. Additional facets are added via `diamondCut` after deployment. This separation also makes the deployment process explicit and auditable.

**The `payable` constructor:** Allows deploying the Diamond with initial ETH funding. This is optional but useful for protocols that need the Diamond to hold ETH from the start.

**The fallback and immutable function:** (Already annotated line-by-line in Chapter 04.)

---

## Part 4: The Facets

### 4.1 DiamondCutFacet.sol

**File:** `contracts/facets/DiamondCutFacet.sol`

```solidity
contract DiamondCutFacet is IDiamondCut {
    function diamondCut(
        FacetCut[] calldata _diamondCut,
        address _init,
        bytes calldata _calldata
    ) external override {
        LibDiamond.enforceIsContractOwner();
        LibDiamond.diamondCut(_diamondCut, _init, _calldata);
    }
}
```

The thinnest possible facet. It does exactly two things:
1. Check that the caller is the owner
2. Delegate to LibDiamond for the actual cut logic

**Why is it so thin?** Separation of concerns. The facet is the interface; the library is the engine. This makes the library reusable by other facets and keeps the facet's bytecode minimal.

### 4.2 DiamondLoupeFacet.sol

**File:** `contracts/facets/DiamondLoupeFacet.sol`

```solidity
contract DiamondLoupeFacet is IDiamondLoupe, IERC165 {
    function facets() external override view returns (Facet[] memory facets_) {
        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        uint256 numFacets = ds.facetAddresses.length;
        facets_ = new Facet[](numFacets);
        for (uint256 i; i < numFacets; i++) {
            address facetAddress_ = ds.facetAddresses[i];
            facets_[i].facetAddress = facetAddress_;
            facets_[i].functionSelectors = ds
                .facetFunctionSelectors[facetAddress_]
                .functionSelectors;
        }
    }
```

**How it works:** Reads the `facetAddresses` array, then for each address, reads its `functionSelectors` array. Assembles both into a `Facet[]` struct and returns it.

**Gas consideration:** `facets()` is a `view` function, so it costs no gas when called off-chain (via `eth_call`). On-chain calls would be expensive due to the loops and memory allocation.

```solidity
    function facetAddress(bytes4 _functionSelector) external override view returns (address) {
        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        return ds.selectorToFacetAndPosition[_functionSelector].facetAddress;
    }
```

**O(1) lookup:** Direct mapping access. No loops needed.

```solidity
    function supportsInterface(bytes4 _interfaceId) external override view returns (bool) {
        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        return ds.supportedInterfaces[_interfaceId];
    }
```

**ERC-165 support:** Simple mapping lookup. The mapping was populated during `DiamondInit.init()`.

### 4.3 OwnershipFacet.sol

**File:** `contracts/facets/OwnershipFacet.sol`

```solidity
contract OwnershipFacet is IERC173 {
    function transferOwnership(address _newOwner) external override {
        LibDiamond.enforceIsContractOwner();
        LibDiamond.setContractOwner(_newOwner);
    }

    function owner() external override view returns (address owner_) {
        owner_ = LibDiamond.contractOwner();
    }
}
```

Another thin facet. All logic lives in `LibDiamond`. The facet is just the external interface.

---

## Part 5: DiamondInit.sol -- The Initializer

**File:** `contracts/upgradeInitializers/DiamondInit.sol`

```solidity
contract DiamondInit {
    function init() external {
        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        ds.supportedInterfaces[type(IERC165).interfaceId] = true;
        ds.supportedInterfaces[type(IDiamondCut).interfaceId] = true;
        ds.supportedInterfaces[type(IDiamondLoupe).interfaceId] = true;
        ds.supportedInterfaces[type(IERC173).interfaceId] = true;
    }
}
```

**When is this called?** During the initial `diamondCut` that adds the Loupe and Ownership facets. The deployment script passes `DiamondInit.address` and `abi.encodeCall(DiamondInit.init, ())` as the init parameters.

**What does `type(IERC165).interfaceId` compute?** It XORs all function selectors in the interface. For single-function interfaces like IERC165, it's just the selector of `supportsInterface(bytes4)`.

**Why a separate contract?** The init function runs via delegatecall. It could theoretically be a function on an existing facet, but using a dedicated contract makes the initialization explicit and reusable.

---

## Part 6: Deployment Flow

### 6.1 Hardhat Deployment (scripts/deploy.js)

```javascript
async function deployDiamond() {
    // Step 1: Deploy DiamondCutFacet
    const diamondCutFacet = await DiamondCutFacet.deploy();

    // Step 2: Deploy Diamond with owner and DiamondCutFacet
    const diamond = await Diamond.deploy(contractOwner.address, diamondCutFacet.address);
    // At this point, diamond only has the diamondCut function

    // Step 3: Deploy DiamondInit
    const diamondInit = await DiamondInit.deploy();

    // Step 4: Deploy remaining facets
    const facets = ['DiamondLoupeFacet', 'OwnershipFacet'];
    // For each facet: deploy and collect selectors

    // Step 5: Build the FacetCut array
    const cut = facets.map(facet => ({
        facetAddress: facet.address,
        action: FacetCutAction.Add,
        functionSelectors: getSelectors(facet)
    }));

    // Step 6: Execute diamondCut with init
    const functionCall = diamondInit.interface.encodeFunctionData('init');
    await diamondCut.diamondCut(cut, diamondInit.address, functionCall);
    // This atomically:
    // - Adds DiamondLoupeFacet selectors
    // - Adds OwnershipFacet selectors
    // - Delegatecalls DiamondInit.init() to register ERC-165 interfaces
}
```

### 6.2 Foundry Test Deployment (test/deployDiamond.t.sol)

```solidity
function testDeployDiamond() public {
    // Step 1: Deploy facets
    dCutFacet = new DiamondCutFacet();
    diamond = new Diamond(address(this), address(dCutFacet));
    dLoupe = new DiamondLoupeFacet();
    ownerF = new OwnershipFacet();

    // Step 2: Build cut struct
    FacetCut[] memory cut = new FacetCut[](2);
    cut[0] = FacetCut({
        facetAddress: address(dLoupe),
        action: FacetCutAction.Add,
        functionSelectors: generateSelectors("DiamondLoupeFacet")
    });
    cut[1] = FacetCut({
        facetAddress: address(ownerF),
        action: FacetCutAction.Add,
        functionSelectors: generateSelectors("OwnershipFacet")
    });

    // Step 3: Execute cut
    IDiamondCut(address(diamond)).diamondCut(cut, address(0x0), "");

    // Step 4: Verify
    DiamondLoupeFacet(address(diamond)).facetAddresses();
}
```

**Key Difference:** The Foundry test skips DiamondInit (passes `address(0)` for init). This means ERC-165 interfaces aren't registered in the test, but the core Diamond functionality works.

**The `generateSelectors` FFI bridge:** Uses `vm.ffi()` to call Node.js (`scripts/genSelectors.js`), which reads Foundry's compiled artifacts, extracts function selectors, and returns them ABI-encoded. This bridges Foundry's Solidity environment with the JavaScript selector computation.

---

## Part 7: Data Flow Diagram -- A Function Call Through the Diamond

```
User calls: Diamond.transfer(0xBob, 100)
    |
    v
Diamond Contract (address: 0xDIAMOND)
    |
    +-- Does Diamond have transfer()? NO
    |
    v
fallback() external payable {
    |
    +-- 1. Load DiamondStorage at keccak256("diamond.standard.diamond.storage")
    |
    +-- 2. Look up: selectorToFacetAndPosition[0xa9059cbb] = {
    |       facetAddress: 0xTokenFacet,
    |       functionSelectorPosition: 0
    |   }
    |
    +-- 3. facet = 0xTokenFacet (not address(0), so proceed)
    |
    +-- 4. Assembly:
    |       calldatacopy(0, 0, calldatasize())  -- copy "0xa9059cbb...Bob...100"
    |       delegatecall(gas(), 0xTokenFacet, 0, calldatasize(), 0, 0)
    |
    v
TokenFacet (address: 0xTOKEN_FACET) -- code runs here
BUT:
    msg.sender = User (preserved through delegatecall)
    address(this) = 0xDIAMOND (proxy's address)
    storage = Diamond's storage
    |
    +-- transfer() runs:
    |       balances[msg.sender] -= 100  // writes to DIAMOND's storage
    |       balances[Bob] += 100          // writes to DIAMOND's storage
    |       emit Transfer(sender, Bob, 100) // emitted from DIAMOND's address
    |       return true
    |
    v
Back in Diamond's fallback:
    returndatacopy(0, 0, returndatasize())  -- copy "true"
    return(0, returndatasize())             -- send "true" back to User
    |
    v
User receives: true
```

---

## Common Mistakes / Pitfalls

1. **Deploying facets but forgetting to cut them into the Diamond.** Deploying a facet doesn't automatically register it. You must call `diamondCut`.

2. **Calling facet functions on the facet address directly instead of through the Diamond.** Direct calls use the facet's own storage, not the Diamond's. Always interact through the Diamond address.

3. **Using `address(this)` in a facet expecting the facet's address.** During delegatecall, `address(this)` returns the Diamond's address.

4. **Not running selectors through the Loupe after a cut.** Always verify your cuts were applied correctly by querying the Loupe.

5. **Forgetting that `generateSelectors` excludes `init(bytes)`.** The Node.js script intentionally skips the initializer selector. If you need to include it, modify the script.

---

## Key Takeaways

1. The Diamond is a thin proxy (constructor + fallback). All logic lives in `LibDiamond` and the facets.

2. `LibDiamond`'s bidirectional mapping (selector -> facet, facet -> selectors) with position tracking enables O(1) operations for all cut and lookup operations.

3. The swap-and-pop algorithm in `removeFunction` provides O(1) array removal at the cost of element ordering (which doesn't matter for the Diamond).

4. The deployment is a two-phase process: (1) deploy Diamond with DiamondCutFacet, (2) use `diamondCut` to add all other facets.

5. The init function during `diamondCut` enables atomic state setup alongside code changes.

6. Every facet is a thin wrapper around `LibDiamond` functions, keeping facet bytecode minimal and logic centralized.

---

## What's Next

In [Chapter 10](./10-security-best-practices-patterns.md), we'll bring everything together with security considerations, advanced Diamond patterns (AppStorage, multi-namespace storage), testing strategies, and a decision matrix for choosing between proxy patterns.
