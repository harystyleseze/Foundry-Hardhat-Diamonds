# 05 - The Transparent Proxy Pattern (EIP-1967) -- From Scratch

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 04 - Fallback, Receive & Assembly](./04-fallback-receive-assembly.md)
> **Goal:** Understand and implement the Transparent Proxy pattern from scratch

---

## Why Does This Exist?

Smart contracts are immutable. Once deployed, the bytecode at an address never changes. But protocols need to fix bugs, add features, and respond to changing requirements. The Transparent Proxy pattern (formalized in EIP-1967) solves this by splitting a contract into two parts:

1. **Proxy** -- holds all state, has a permanent address, delegates calls
2. **Implementation** -- holds all logic, can be swapped out

Users interact with the proxy address forever. When you "upgrade," you deploy new logic and update the proxy to point to it. The state stays in the proxy, untouched.

---

## The Mental Model

Think of a government office:
- The **building** (proxy) has a fixed address that citizens know
- The **staff** (implementation) can be replaced without moving the building
- The **filing cabinets** (storage) stay in the building, regardless of staff changes
- The **building manager** (admin) decides when to change staff, but doesn't serve citizens directly

The "Transparent" part means: when the admin calls the proxy, they interact with the proxy's admin functions. When anyone else calls, they're transparently forwarded to the implementation. The proxy is "transparent" -- invisible to regular users.

---

## Part 1: The Problem -- Why Naive Proxies Break

### Attempt 1: The Storage Collision Problem

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

// BROKEN: Do NOT use this in production
contract NaiveProxy {
    address public implementation;  // Slot 0
    address public admin;           // Slot 1

    fallback() external payable {
        (bool success, ) = implementation.delegatecall(msg.data);
        require(success);
    }
}

contract TokenV1 {
    uint256 public totalSupply;  // Slot 0 -- COLLIDES with proxy's `implementation`!
    mapping(address => uint256) public balances;  // Slot 1 -- COLLIDES with proxy's `admin`!

    function mint(address to, uint256 amount) external {
        totalSupply += amount;     // Corrupts the implementation address!
        balances[to] += amount;    // Corrupts the admin address!
    }
}
```

When `TokenV1.mint()` runs via delegatecall:
- `totalSupply += amount` writes to slot 0 of the PROXY -- overwriting `implementation`
- The proxy is now bricked because `implementation` points to garbage

### Attempt 2: The Function Selector Clash Problem

Even if we fix storage collisions, there's another problem:

```solidity
contract BetterProxy {
    // ... (implementation stored at safe slot)

    // Admin function to upgrade
    function upgradeTo(address newImpl) external {
        // Only admin can upgrade
    }

    fallback() external payable {
        // Forward to implementation
    }
}

contract ImplementationV1 {
    // What if the implementation also has a function called upgradeTo?
    function upgradeTo(address newVersion) external {
        // This is a completely different function!
        // But it has the SAME selector as the proxy's upgradeTo!
    }
}
```

When a user calls `upgradeTo()`, should the proxy execute its own `upgradeTo` (admin function) or forward to the implementation's `upgradeTo`? If selectors clash, the proxy's function wins -- the implementation's function becomes unreachable.

---

## Part 2: EIP-1967 -- The Storage Slot Standard

EIP-1967 solves the storage collision problem by defining **standardized storage slots** for proxy metadata:

```solidity
// Implementation slot:
bytes32 constant IMPLEMENTATION_SLOT =
    bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);
// = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc

// Admin slot:
bytes32 constant ADMIN_SLOT =
    bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1);
// = 0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103

// Beacon slot (for beacon proxies):
bytes32 constant BEACON_SLOT =
    bytes32(uint256(keccak256("eip1967.proxy.beacon")) - 1);
```

### Why "Minus 1"?

The `-1` is a security measure. Here's the reasoning:

1. `keccak256("eip1967.proxy.implementation")` produces a hash
2. This hash COULD theoretically be the starting slot of a mapping (if some mapping's base slot + key hashed to this value)
3. By subtracting 1, we get a slot that CANNOT be the result of a keccak256 hash (because keccak256 is collision-resistant -- if `H` is a keccak256 output, `H-1` is not)
4. And the slot also cannot be a sequential Solidity slot (those are small numbers: 0, 1, 2, ...)

This makes the slot mathematically guaranteed to not collide with any Solidity-generated storage location.

### Reading and Writing EIP-1967 Slots

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library EIP1967 {
    bytes32 internal constant IMPLEMENTATION_SLOT =
        bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);

    bytes32 internal constant ADMIN_SLOT =
        bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1);

    function getImplementation() internal view returns (address impl) {
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
    }

    function setImplementation(address impl) internal {
        assembly {
            sstore(IMPLEMENTATION_SLOT, impl)
        }
    }

    function getAdmin() internal view returns (address admin) {
        assembly {
            admin := sload(ADMIN_SLOT)
        }
    }

    function setAdmin(address admin) internal {
        assembly {
            sstore(ADMIN_SLOT, admin)
        }
    }
}
```

---

## Part 3: The Transparent Proxy Pattern -- Solving Selector Clashes

The Transparent Proxy pattern solves the selector clash problem with a simple rule:

**If the caller is the admin, execute proxy admin functions. If the caller is anyone else, forward to the implementation.**

```
Caller == Admin:
  - Call hits proxy's own functions (upgradeTo, changeAdmin, etc.)
  - NEVER forwards to implementation
  - Admin cannot call implementation functions through the proxy

Caller != Admin:
  - ALL calls are forwarded to implementation via delegatecall
  - Proxy functions are invisible
  - Users cannot call proxy admin functions
```

This means the admin and users see **different interfaces** at the same address:
- Admin sees: `upgradeTo()`, `changeAdmin()`, `implementation()`
- Users see: whatever the implementation exposes (e.g., `transfer()`, `balanceOf()`)

### The Trade-off

Every non-admin call requires checking `msg.sender != admin`. This costs extra gas (~2100 gas for the `SLOAD` to read the admin slot). The UUPS pattern (Chapter 06) eliminates this overhead.

---

## Part 4: From-Scratch Implementation

### The Complete Transparent Proxy

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title TransparentProxy
/// @notice A complete EIP-1967 Transparent Proxy implementation from scratch
/// @dev Admin calls execute proxy functions; all other calls forward to implementation
contract TransparentProxy {
    // ============ EIP-1967 Storage Slots ============

    /// @dev keccak256("eip1967.proxy.implementation") - 1
    bytes32 private constant IMPLEMENTATION_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    /// @dev keccak256("eip1967.proxy.admin") - 1
    bytes32 private constant ADMIN_SLOT =
        0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103;

    // ============ Events ============

    event Upgraded(address indexed implementation);
    event AdminChanged(address previousAdmin, address newAdmin);

    // ============ Errors ============

    error NotAdmin();
    error InvalidImplementation();
    error InvalidAdmin();

    // ============ Constructor ============

    /// @param _implementation Address of the initial implementation
    /// @param _admin Address of the proxy admin
    constructor(address _implementation, address _admin) {
        if (_admin == address(0)) revert InvalidAdmin();
        _setImplementation(_implementation);
        _setAdmin(_admin);
    }

    // ============ Admin Functions ============
    // These are only callable by the admin. When admin calls, these execute.
    // When anyone else calls, the fallback forwards to implementation.

    /// @notice Returns the current implementation address (admin only)
    function implementation() external returns (address) {
        _requireAdmin();
        return _getImplementation();
    }

    /// @notice Upgrade to a new implementation (admin only)
    /// @param newImplementation Address of the new implementation
    function upgradeTo(address newImplementation) external {
        _requireAdmin();
        _setImplementation(newImplementation);
    }

    /// @notice Upgrade and call an initialization function (admin only)
    /// @param newImplementation Address of the new implementation
    /// @param data Calldata for the initialization function
    function upgradeToAndCall(
        address newImplementation,
        bytes calldata data
    ) external payable {
        _requireAdmin();
        _setImplementation(newImplementation);

        // Call the initialization function on the new implementation
        (bool success, bytes memory returnData) = newImplementation.delegatecall(data);
        if (!success) {
            // Bubble up the revert reason
            assembly {
                revert(add(returnData, 0x20), mload(returnData))
            }
        }
    }

    /// @notice Change the admin address (admin only)
    /// @param newAdmin Address of the new admin
    function changeAdmin(address newAdmin) external {
        _requireAdmin();
        if (newAdmin == address(0)) revert InvalidAdmin();
        emit AdminChanged(_getAdmin(), newAdmin);
        _setAdmin(newAdmin);
    }

    // ============ Fallback ============

    /// @notice Forwards all non-admin calls to the implementation
    fallback() external payable {
        // If caller is admin, they've called a function that doesn't exist
        // on the proxy. This is a mistake -- admin should only call admin functions.
        // We still forward to avoid unexpected reverts, but in stricter
        // implementations, you might revert here for admin calls.
        _fallback();
    }

    receive() external payable {
        _fallback();
    }

    // ============ Internal Functions ============

    function _fallback() private {
        // Admin calls should NOT be forwarded (transparent pattern)
        // In OpenZeppelin's implementation, admin calls to non-admin functions revert.
        // For educational clarity, we forward all non-admin calls.
        if (msg.sender == _getAdmin()) {
            // Admin is calling a non-admin function -- revert to prevent confusion
            revert("TransparentProxy: admin cannot fallback to implementation");
        }

        address impl = _getImplementation();
        assembly {
            calldatacopy(0, 0, calldatasize())
            let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)
            returndatacopy(0, 0, returndatasize())
            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }

    function _requireAdmin() private view {
        if (msg.sender != _getAdmin()) revert NotAdmin();
    }

    function _getImplementation() private view returns (address impl) {
        assembly {
            impl := sload(IMPLEMENTATION_SLOT)
        }
    }

    function _setImplementation(address newImplementation) private {
        // Verify the new implementation has code
        uint256 codeSize;
        assembly {
            codeSize := extcodesize(newImplementation)
        }
        if (codeSize == 0) revert InvalidImplementation();

        assembly {
            sstore(IMPLEMENTATION_SLOT, newImplementation)
        }
        emit Upgraded(newImplementation);
    }

    function _getAdmin() private view returns (address admin) {
        assembly {
            admin := sload(ADMIN_SLOT)
        }
    }

    function _setAdmin(address newAdmin) private {
        assembly {
            sstore(ADMIN_SLOT, newAdmin)
        }
    }
}
```

### The Implementation Contract with Initializer

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title Initializable
/// @notice Base contract that provides an initializer guard
abstract contract Initializable {
    uint8 private _initialized;
    bool private _initializing;

    error AlreadyInitialized();

    modifier initializer() {
        if (_initialized != 0) revert AlreadyInitialized();
        _initialized = 1;
        _initializing = true;
        _;
        _initializing = false;
    }
}

/// @title TokenV1
/// @notice Example implementation that uses an initializer instead of constructor
contract TokenV1 is Initializable {
    // State variables -- these use the PROXY's storage
    string public name;
    string public symbol;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    address public owner;

    /// @notice Initialize the token (replaces constructor)
    function initialize(
        string memory _name,
        string memory _symbol,
        address _owner
    ) external initializer {
        name = _name;
        symbol = _symbol;
        owner = _owner;
    }

    function mint(address to, uint256 amount) external {
        require(msg.sender == owner, "Not owner");
        totalSupply += amount;
        balanceOf[to] += amount;
    }
}

/// @title TokenV2
/// @notice Upgraded implementation that adds burning
contract TokenV2 is Initializable {
    // MUST keep the same layout as V1
    string public name;           // Same slot as V1
    string public symbol;         // Same slot as V1
    uint256 public totalSupply;   // Same slot as V1
    mapping(address => uint256) public balanceOf;  // Same slot as V1
    address public owner;         // Same slot as V1

    // NEW variables added at the end (safe!)
    bool public paused;           // New slot -- appended after V1's layout

    function mint(address to, uint256 amount) external {
        require(msg.sender == owner, "Not owner");
        require(!paused, "Paused");
        totalSupply += amount;
        balanceOf[to] += amount;
    }

    function burn(address from, uint256 amount) external {
        require(msg.sender == owner, "Not owner");
        require(balanceOf[from] >= amount, "Insufficient");
        totalSupply -= amount;
        balanceOf[from] -= amount;
    }

    function setPaused(bool _paused) external {
        require(msg.sender == owner, "Not owner");
        paused = _paused;
    }
}
```

### The Deployment and Upgrade Flow

```solidity
// PSEUDO-CODE: Deployment sequence

// Step 1: Deploy the implementation
TokenV1 tokenV1 = new TokenV1();

// Step 2: Deploy the proxy pointing to the implementation
TransparentProxy proxy = new TransparentProxy(
    address(tokenV1),   // implementation
    adminAddress         // admin
);

// Step 3: Initialize via the proxy (delegatecall to tokenV1.initialize)
TokenV1(address(proxy)).initialize("MyToken", "MTK", ownerAddress);
// This writes name, symbol, owner to the PROXY's storage

// Step 4: Users interact with the proxy address
TokenV1(address(proxy)).mint(userAddress, 1000);
// This calls proxy.fallback() -> delegatecall to tokenV1.mint()
// totalSupply and balanceOf are in the PROXY's storage

// Step 5: Upgrade -- deploy new implementation and update proxy
TokenV2 tokenV2 = new TokenV2();
TransparentProxy(address(proxy)).upgradeTo(address(tokenV2));
// Admin calls upgradeTo on the proxy
// Now the proxy points to tokenV2

// Step 6: New functions are available, old state is preserved
TokenV2(address(proxy)).burn(userAddress, 500);
// totalSupply and balanceOf still have their V1 values!
// The burn function reduces them correctly.
```

---

## Part 5: The Initializer Problem -- Why Constructors Don't Work

This is one of the most common sources of confusion with proxies:

```
Constructor execution flow:
1. Deploy TokenV1 -> constructor runs -> sets state on TokenV1's storage
2. Deploy Proxy(TokenV1) -> Proxy's constructor runs -> sets admin, impl on Proxy's storage
3. User calls Proxy.mint() -> delegatecall to TokenV1.mint() -> uses Proxy's storage

Problem: TokenV1's constructor set state on TokenV1's own storage,
         but the proxy's storage was never initialized!
         The proxy's name, symbol, owner are all zero!
```

The solution: replace the constructor with an `initialize()` function that:
1. Can only be called once (the `initializer` modifier)
2. Is called through the proxy (so it writes to the proxy's storage)
3. Sets up the same state that a constructor would

```
Correct flow with initializer:
1. Deploy TokenV1 (constructor does nothing important)
2. Deploy Proxy(TokenV1)
3. Call Proxy.initialize("MyToken", "MTK", owner)
   -> delegatecall to TokenV1.initialize()
   -> writes name, symbol, owner to PROXY's storage
4. Now the proxy's storage is properly initialized!
```

### The Double-Initialization Attack

If you forget the `initializer` guard, an attacker can call `initialize()` again and reset the owner:

```solidity
// VULNERABLE: No initialization guard
contract VulnerableToken {
    address public owner;

    function initialize(address _owner) external {
        owner = _owner;  // Can be called by anyone, anytime!
    }
}

// Attacker calls: VulnerableToken(proxy).initialize(attackerAddress)
// Now attacker is the owner!
```

Always use an initialization guard that prevents re-initialization.

---

## Part 6: Limitations of the Transparent Proxy

| Limitation | Explanation |
|-----------|-------------|
| **Gas overhead** | Every call checks `msg.sender == admin` (~2100 gas SLOAD) |
| **Admin can't use implementation** | Admin is blocked from calling implementation functions through proxy |
| **Single implementation** | Can only point to one implementation contract |
| **24KB limit** | The implementation still has the 24KB bytecode limit |
| **Selector collisions** | If admin function selectors match implementation functions, the implementation function is shadowed for non-admin users (rare but possible) |

These limitations motivate the UUPS pattern (Chapter 06) and the Diamond pattern (Chapters 08-09).

---

## Connecting to the Codebase

This repository doesn't use a Transparent Proxy -- it uses the Diamond pattern. But the concepts are shared:

- **EIP-1967 storage slots** are conceptually identical to Diamond Storage (`keccak256("namespace") - 1` vs `keccak256("namespace")`)
- **The initializer pattern** is used in `DiamondInit.sol` -- called during `diamondCut` via delegatecall
- **The `extcodesize` check** is identical in concept to `LibDiamond.enforceHasContractCode()`
- **The fallback pattern** is the same: catch all calls, look up implementation, delegatecall, forward return data

---

## Common Mistakes / Pitfalls

1. **Deploying the implementation but forgetting to initialize the proxy.** The proxy's storage starts empty. You must call `initialize()` through the proxy.

2. **Calling `initialize()` on the implementation directly.** This sets state on the implementation's storage, not the proxy's. Always initialize through the proxy.

3. **Changing state variable order in V2.** New variables must be APPENDED after V1's layout. Never insert, remove, or reorder.

4. **Making admin calls to implementation functions.** The Transparent Proxy blocks this by design. If the admin needs to interact with the implementation, they should use a separate EOA.

5. **Forgetting to protect initialize() from re-calling.** Always use an `initializer` modifier that prevents calling it twice.

---

## Key Takeaways

1. The Transparent Proxy solves two problems: storage collisions (via EIP-1967 slots) and selector clashes (via admin/user separation).

2. EIP-1967 uses `keccak256("name") - 1` to generate storage slots that provably can't collide with Solidity's sequential layout or hash-based mappings.

3. Admin calls execute proxy functions. All other calls are forwarded to the implementation. The proxy is "transparent" to regular users.

4. Constructors don't work with proxies. Use initializer functions with re-entrancy guards.

5. The main limitation is gas overhead: every call checks `msg.sender == admin`, costing ~2100 extra gas.

---

## What's Next

In [Chapter 06](./06-uups-proxy.md), we'll implement the UUPS proxy pattern, which eliminates the admin check overhead by moving upgrade logic into the implementation itself. Simpler proxy, more efficient calls -- but with a new danger: bricking.
