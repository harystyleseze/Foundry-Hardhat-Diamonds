# 03 - `delegatecall` -- The Mechanism That Makes Proxies Possible

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 01 - EVM Foundations](./01-evm-foundations.md), [Chapter 02 - Function Selectors](./02-function-selectors-and-calldata.md)
> **Goal:** Deeply understand `delegatecall` -- the single opcode that enables every proxy pattern

---

## Why Does This Exist?

Smart contracts on Ethereum are **immutable**. Once deployed, you cannot change the bytecode. But requirements change, bugs are found, and protocols evolve. How do you upgrade something that can't be changed?

The answer is `delegatecall` -- an EVM opcode that lets one contract **execute another contract's code in its own storage context**. The proxy contract holds the state and delegates execution to an implementation contract that holds the logic. When you want to "upgrade," you just point the proxy to a new implementation. The state stays intact.

Every proxy pattern -- Transparent, UUPS, Minimal, Diamond -- is built on `delegatecall`. If you understand this one mechanism deeply, all proxy patterns become variations on a single theme.

---

## The Mental Model

Imagine you own a restaurant (your proxy contract). You have:
- A **kitchen** (storage) with ingredients and dishes
- A **recipe book** (bytecode/logic)

One day you want to change the menu. You can't rebuild the kitchen (storage is permanent). But you can **hire a new chef** (new implementation) who brings their own recipe book. The chef cooks in YOUR kitchen, using YOUR ingredients, following THEIR recipes.

That's `delegatecall`:
- **Your kitchen** = proxy's storage
- **Their recipes** = implementation's code
- **The chef works in your kitchen** = implementation code executes against proxy storage
- **Customers still come to your restaurant** = users interact with the proxy address

---

## Part 1: The Three Ways to Call Another Contract

The EVM provides three opcodes for inter-contract calls:

### 1.1 `call` -- The Normal Call

```solidity
// Contract A calls Contract B
// B's code runs in B's context: B's storage, B's address
(bool success, bytes memory data) = addressB.call(
    abi.encodeWithSignature("setValue(uint256)", 42)
);
```

| Property | Value |
|----------|-------|
| `msg.sender` in B | Address of A |
| `address(this)` in B | Address of B |
| Storage used | B's storage |
| Code executed | B's code |

### 1.2 `delegatecall` -- Execute Their Code in My Context

```solidity
// Contract A delegatecalls Contract B
// B's code runs in A's context: A's storage, A's address
(bool success, bytes memory data) = addressB.delegatecall(
    abi.encodeWithSignature("setValue(uint256)", 42)
);
```

| Property | Value |
|----------|-------|
| `msg.sender` in B's code | **Original caller of A** (preserved!) |
| `address(this)` in B's code | **Address of A** (not B!) |
| Storage used | **A's storage** (not B's!) |
| Code executed | B's code |

### 1.3 `staticcall` -- Read-Only Call

```solidity
// Like call, but reverts if the called code tries to modify state
(bool success, bytes memory data) = addressB.staticcall(
    abi.encodeWithSignature("getValue()")
);
```

### The Complete Comparison Table

```
User -> Contract A -> Contract B
         (proxy)      (implementation)

Regular call:
  User ----call----> A ----call----> B
  In B: msg.sender = A, address(this) = B, storage = B's

delegatecall:
  User ----call----> A --delegatecall--> B's CODE only
  In B's code: msg.sender = User, address(this) = A, storage = A's

staticcall:
  User ----call----> A --staticcall--> B
  In B: msg.sender = A, address(this) = B, storage = B's (read-only)
```

---

## Part 2: delegatecall in Practice -- A Complete Example

Let's build a minimal example that demonstrates every aspect of `delegatecall`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice The implementation -- provides logic but no state
contract Logic {
    // CRITICAL: These variables exist to define storage layout.
    // During delegatecall, these map to the CALLER's storage slots.
    uint256 public value;      // Slot 0
    address public sender;     // Slot 1

    function setValue(uint256 _value) external {
        value = _value;        // Writes to slot 0 of the CALLER
        sender = msg.sender;   // Writes to slot 1 of the CALLER
        // msg.sender is the ORIGINAL caller (User), not the proxy!
    }

    function getInfo() external view returns (
        address thisAddress,
        address msgSender,
        uint256 storedValue
    ) {
        thisAddress = address(this);  // Returns the PROXY's address during delegatecall
        msgSender = msg.sender;       // Returns the ORIGINAL caller
        storedValue = value;          // Reads from the PROXY's slot 0
    }
}

/// @notice The proxy -- holds state, delegates execution
contract Proxy {
    uint256 public value;      // Slot 0 -- MUST match Logic's layout
    address public sender;     // Slot 1 -- MUST match Logic's layout

    address public implementation;  // Slot 2 -- proxy's own variable

    constructor(address _implementation) {
        implementation = _implementation;
    }

    /// @notice Forward all calls to the implementation via delegatecall
    fallback() external payable {
        (bool success, bytes memory data) = implementation.delegatecall(msg.data);
        require(success, "Delegatecall failed");

        // Forward the return data
        assembly {
            return(add(data, 0x20), mload(data))
        }
    }
}
```

### What Happens Step by Step

```
1. User calls Proxy.setValue(42)
2. Proxy has no setValue function -> fallback() triggers
3. fallback() does: implementation.delegatecall(msg.data)
4. Logic.setValue runs, but in Proxy's context:
   - value = 42      writes to Proxy's slot 0 (Proxy.value becomes 42)
   - sender = msg.sender  writes to Proxy's slot 1 (Proxy.sender becomes User's address)
5. Logic's own storage is UNTOUCHED
6. Proxy.value is now 42
7. Proxy.sender is now User's address (NOT Proxy's address!)
```

**The Thinking Process:** Notice that `msg.sender` inside Logic's code is the **User**, not the Proxy. This is critical for access control in proxied contracts. When a facet in a Diamond checks `msg.sender`, it sees the actual human/contract that initiated the call, not the Diamond proxy. This is why access control "just works" through proxies.

---

## Part 3: The Storage Layout Matching Requirement

This is the most important safety requirement of `delegatecall`:

**The caller and callee MUST have compatible storage layouts for any slots that both access.**

### What Happens When Layouts Don't Match

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice Implementation with one layout
contract ImplementationV1 {
    uint256 public value;      // Slot 0
    address public owner;      // Slot 1
}

/// @notice BAD V2: Changed slot order -- THIS WILL CORRUPT DATA
contract BadImplementationV2 {
    address public owner;      // Slot 0 -- WAS value in V1!
    uint256 public value;      // Slot 1 -- WAS owner in V1!
    uint256 public newFeature; // Slot 2 -- New variable (this is fine)
}

/// @notice GOOD V2: Only appends new variables -- safe
contract GoodImplementationV2 {
    uint256 public value;      // Slot 0 -- Same as V1
    address public owner;      // Slot 1 -- Same as V1
    uint256 public newFeature; // Slot 2 -- Appended at the end (safe!)
}
```

### The Corruption Scenario

```
Before upgrade (V1):
  Slot 0 = 1000 (value)
  Slot 1 = 0xAlice (owner)

After upgrading to BadV2 and reading:
  owner (slot 0) reads 1000 -- WRONG! This was value!
  value (slot 1) reads 0xAlice as uint256 -- WRONG! This was owner!
```

### The Rule

**When upgrading implementations, you can:**
- ADD new state variables at the END
- Keep existing variables in the same order

**You must NEVER:**
- Reorder existing variables
- Remove variables from the middle
- Change variable types (uint256 to address, etc.)
- Change inheritance order (this changes slot assignments)

---

## Part 4: delegatecall in Assembly -- How Diamond.sol Does It

The proxy contracts in production don't use Solidity's high-level `delegatecall`. They use **inline assembly** for maximum efficiency and control. Let's walk through `Diamond.sol`'s fallback function line by line:

```solidity
// From contracts/Diamond.sol, lines 32-58

fallback() external payable {
    // Step 1: Get diamond storage
    LibDiamond.DiamondStorage storage ds;
    bytes32 position = LibDiamond.DIAMOND_STORAGE_POSITION;
    assembly {
        ds.slot := position
    }
```

**Lines 33-38:** Load the Diamond's storage struct. The `ds.slot := position` trick tells Solidity to treat `position` (a keccak256 hash) as the storage slot where `DiamondStorage` begins. This is the Diamond Storage pattern we'll explore in Chapter 08.

```solidity
    // Step 2: Look up which facet handles this function selector
    address facet = ds.selectorToFacetAndPosition[msg.sig].facetAddress;
    require(facet != address(0), "Diamond: Function does not exist");
```

**Lines 40-41:** Use `msg.sig` (the 4-byte selector from Chapter 02) to find the facet address that handles this function. If no facet is registered for this selector, revert.

```solidity
    // Step 3: Execute the facet's code via delegatecall (assembly)
    assembly {
        // 3a. Copy the entire calldata to memory starting at position 0
        calldatacopy(0, 0, calldatasize())
```

**Line 45:** `calldatacopy(destOffset, offset, size)` -- Copy all calldata (selector + arguments) from calldata into memory at position 0. This prepares the data to be forwarded to the facet.

```solidity
        // 3b. Execute delegatecall to the facet
        let result := delegatecall(gas(), facet, 0, calldatasize(), 0, 0)
```

**Line 47:** The actual delegatecall:
- `gas()` -- Forward all remaining gas
- `facet` -- The address to delegatecall to
- `0` -- Input data starts at memory position 0
- `calldatasize()` -- Input data length
- `0, 0` -- Don't allocate memory for return data yet (we'll handle it manually)

```solidity
        // 3c. Copy the return data into memory
        returndatacopy(0, 0, returndatasize())
```

**Line 49:** `returndatacopy(destOffset, offset, size)` -- Copy whatever the facet returned (or its revert reason) into memory at position 0.

```solidity
        // 3d. Either return the data or revert with it
        switch result
        case 0 {
            // delegatecall failed -- revert with the error data
            revert(0, returndatasize())
        }
        default {
            // delegatecall succeeded -- return the data
            return(0, returndatasize())
        }
    }
}
```

**Lines 51-57:** Check the result:
- `result == 0` means the delegatecall reverted. Forward the revert reason.
- `result != 0` (default) means success. Forward the return data.

### Why Assembly Instead of High-Level Solidity?

```solidity
// High-level Solidity version (LESS efficient):
fallback() external payable {
    (bool success, bytes memory data) = facet.delegatecall(msg.data);
    if (!success) {
        assembly { revert(add(data, 0x20), mload(data)) }
    }
    assembly { return(add(data, 0x20), mload(data)) }
}
```

The high-level version:
1. Copies calldata to memory (automatic)
2. Does the delegatecall
3. **Allocates NEW memory** for the return data (`bytes memory data`)
4. Requires you to skip the length prefix (`add(data, 0x20)`)

The assembly version:
1. Copies calldata to memory position 0 (overwrites free memory, which is fine since we're about to return)
2. Does the delegatecall
3. Copies return data **directly to position 0** (no allocation overhead)
4. Returns or reverts immediately

The assembly version saves gas by avoiding memory allocation and the ABI decoding overhead. For a function that runs on EVERY proxy call, this optimization matters.

---

## Part 5: The Silent Danger -- delegatecall to an EOA

One of the most dangerous aspects of `delegatecall` is that it **does not revert** if the target address has no code:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract DangerousProxy {
    address public implementation;

    constructor(address _impl) {
        implementation = _impl;
    }

    fallback() external payable {
        // If implementation is an EOA (externally owned account),
        // this delegatecall SUCCEEDS with empty return data!
        // It does NOT revert!
        (bool success, ) = implementation.delegatecall(msg.data);
        // success == true, even though no code was executed!
    }
}
```

**Why?** The EVM's `DELEGATECALL` opcode returns success if the target has no code -- it's treated as a no-op. This means if your implementation address is wrong, empty, or self-destructed, calls silently succeed without doing anything.

### How This Repo Protects Against It

`LibDiamond.sol` (lines 310-316) checks for code before registering a facet:

```solidity
function enforceHasContractCode(address _contract) internal view {
    uint256 contractSize;
    assembly {
        contractSize := extcodesize(_contract)
    }
    if (contractSize <= 0) revert NoCode();
}
```

`extcodesize` returns the size of the bytecode at an address. If it's 0, the address is either an EOA or an empty contract. This check is called in `addFacet()` (line 210) before any facet is registered in the Diamond.

**The Thinking Process:** This is a defense-in-depth measure. Without it, someone could accidentally (or maliciously) point a selector at an empty address. All calls to that selector would silently succeed, returning nothing -- which could be interpreted as a successful transfer returning false, or a balance of zero, etc. The `extcodesize` check prevents this at registration time.

---

## Part 6: Building a Minimal Proxy from Scratch

Let's build the simplest possible proxy to crystallize the concept:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @notice A minimal proxy that demonstrates delegatecall fundamentals
contract MinimalProxy {
    /// @dev Storage slot for the implementation address
    /// Using a random slot prevents collision with implementation's storage
    bytes32 private constant IMPL_SLOT =
        bytes32(uint256(keccak256("minimal.proxy.implementation")) - 1);

    constructor(address _implementation) {
        // Store implementation address in a random slot
        assembly {
            sstore(IMPL_SLOT, _implementation)
        }
    }

    /// @notice Read the current implementation address
    function _getImplementation() internal view returns (address impl) {
        assembly {
            impl := sload(IMPL_SLOT)
        }
    }

    fallback() external payable {
        address impl = _getImplementation();

        assembly {
            // Copy calldata
            calldatacopy(0, 0, calldatasize())

            // delegatecall to implementation
            let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)

            // Copy return data
            returndatacopy(0, 0, returndatasize())

            // Forward result
            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }

    receive() external payable {}
}

/// @notice Example implementation contract
contract CounterV1 {
    uint256 public count;  // This will use the proxy's slot 0

    function increment() external {
        count += 1;
    }

    function getCount() external view returns (uint256) {
        return count;
    }
}

/// @notice Upgraded implementation -- adds decrement
contract CounterV2 {
    uint256 public count;  // Slot 0 -- MUST match V1

    function increment() external {
        count += 1;
    }

    function decrement() external {
        require(count > 0, "Cannot go below zero");
        count -= 1;
    }

    function getCount() external view returns (uint256) {
        return count;
    }
}
```

### Deployment and Upgrade Flow

```
1. Deploy CounterV1 at address 0xIMPL_V1
2. Deploy MinimalProxy(0xIMPL_V1) at address 0xPROXY
3. Call 0xPROXY.increment() three times:
   - Proxy.fallback() -> delegatecall to CounterV1.increment()
   - Proxy's slot 0 (count) becomes 3
4. Deploy CounterV2 at address 0xIMPL_V2
5. Update proxy's implementation to 0xIMPL_V2 (need to add this function!)
6. Call 0xPROXY.decrement():
   - Proxy.fallback() -> delegatecall to CounterV2.decrement()
   - Proxy's slot 0 (count) becomes 2
7. The count was PRESERVED across the upgrade!
```

**The Thinking Process:** Notice that `CounterV1` and `CounterV2` are completely separate contracts with their own addresses. The proxy doesn't care about their bytecode -- it just delegatecalls to whatever address is stored in `IMPL_SLOT`. The state (count = 3) lives in the proxy's storage. When you "upgrade" by changing the implementation address, the new code operates on the same storage. That's why `count` is preserved.

---

## Part 7: The delegatecall Chain -- How Context Propagates

What happens with nested delegatecalls?

```
User -> Proxy -> (delegatecall) -> Facet A -> (delegatecall) -> Library B
```

At every level of delegatecall:
- `msg.sender` is still the **User**
- `address(this)` is still the **Proxy**
- Storage is still the **Proxy's** storage

delegatecall context is **fully transitive**. This is why Diamond facets can call `LibDiamond.diamondStorage()` and access the Diamond's storage -- because the library code runs via delegatecall from the Diamond proxy.

```solidity
// In DiamondCutFacet.sol (called via delegatecall from Diamond):
function diamondCut(...) external override {
    LibDiamond.enforceIsContractOwner();  // Reads Diamond's storage
    LibDiamond.diamondCut(...);            // Writes to Diamond's storage
    // All of this works because:
    // - DiamondCutFacet code runs in Diamond's context (delegatecall)
    // - LibDiamond is a library, so its functions are also delegatecall'd
    // - msg.sender is the original caller, not the Diamond
    // - Storage reads/writes go to the Diamond's storage
}
```

---

## Part 8: Common delegatecall Patterns

### Pattern 1: Proxy with Upgrade Mechanism

```solidity
// The implementation needs an upgradeTo function
// that writes the new address to the proxy's storage
function upgradeTo(address newImplementation) external {
    require(msg.sender == owner, "Not owner");
    // This writes to the PROXY's storage (because we're in delegatecall)
    assembly {
        sstore(IMPL_SLOT, newImplementation)
    }
}
```

### Pattern 2: Initializer Instead of Constructor

```solidity
// Constructors DON'T work with proxies because:
// - The constructor runs ONCE during deployment of the IMPLEMENTATION
// - It sets state on the IMPLEMENTATION's storage
// - The proxy's storage is never initialized!

// Instead, use an initializer:
contract ImplementationV1 {
    bool private initialized;
    address public owner;

    function initialize(address _owner) external {
        require(!initialized, "Already initialized");
        initialized = true;
        owner = _owner;
        // This runs via delegatecall, so it sets the PROXY's storage
    }
}
```

### Pattern 3: Storage Gap for Future Variables

```solidity
contract ImplementationV1 {
    uint256 public value;
    address public owner;
    // Reserve 48 slots for future use
    uint256[48] private __gap;
    // Total: 50 slots reserved for this base contract
}

contract ImplementationV2 is ImplementationV1 {
    // Can safely add new variables by shrinking the gap
    uint256 public newFeature;
    // uint256[47] private __gap; // Reduce gap by 1
}
```

---

## Common Mistakes / Pitfalls

1. **Storage layout mismatch between proxy and implementation.** The #1 source of proxy bugs. Always ensure compatible layouts (see Chapter 01).

2. **Forgetting that constructors don't work.** The constructor initializes the implementation's storage, not the proxy's. Use initializers instead.

3. **Not checking for contract code at the target.** delegatecall to an EOA silently succeeds. Always verify with `extcodesize`.

4. **Assuming `address(this)` returns the implementation's address.** During delegatecall, `address(this)` returns the proxy's address. This affects balance checks, self-references, and event source addresses.

5. **Changing inheritance order between upgrades.** Adding a base contract before existing ones shifts all slot assignments. Always add new base contracts at the end.

6. **Using `immutable` or `constant` variables that should be proxied.** `immutable` values are embedded in bytecode, not storage. They will use the implementation's values, not the proxy's. This can be intentional or a bug, depending on context.

---

## Key Takeaways

1. `delegatecall` executes another contract's code in the caller's context -- preserving `msg.sender`, `address(this)`, and using the caller's storage.

2. This is the mechanism that enables ALL proxy patterns: the proxy holds state, the implementation provides logic.

3. Storage layouts MUST be compatible between proxy and implementation. Mismatched layouts cause silent data corruption.

4. `delegatecall` to an address with no code **silently succeeds**. Always check `extcodesize`.

5. Constructors don't work with proxies because they run in the implementation's context. Use initializer functions instead.

6. In the Diamond pattern, the fallback function looks up `msg.sig` in a selector-to-facet mapping and delegatecalls to the correct facet. All facet code runs against the Diamond's storage.

---

## What's Next

In [Chapter 04](./04-fallback-receive-assembly.md), we'll deep-dive into the fallback function mechanics and the Yul assembly language. You'll understand every opcode used in Diamond.sol's fallback and be able to write your own proxy routing logic from scratch.
