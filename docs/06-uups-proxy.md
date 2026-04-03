# 06 - UUPS Proxies (EIP-1822) -- Upgrade Logic in the Implementation

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 05 - Transparent Proxy / EIP-1967](./05-proxy-pattern-eip1967.md)
> **Goal:** Understand UUPS proxies, implement from scratch, and learn why they can brick

---

## Why Does This Exist?

The Transparent Proxy (Chapter 05) works but has a structural inefficiency: it checks `msg.sender == admin` on **every single call**, even though upgrades happen rarely. For a DeFi protocol handling thousands of transactions per day, that extra ~2100 gas per call adds up.

The Universal Upgradeable Proxy Standard (UUPS, EIP-1822) asks a simple question: **What if we moved the upgrade logic out of the proxy and into the implementation?**

The proxy becomes ultra-minimal: just a fallback that delegatecalls. No admin check, no routing logic. The implementation contract contains the `upgradeTo()` function. Since `upgradeTo()` runs via delegatecall, it writes to the proxy's storage -- updating the implementation address stored in the proxy.

---

## The Mental Model

Back to the restaurant analogy:
- **Transparent Proxy:** The restaurant has a doorman (admin check) who inspects every customer. If the owner walks in, the doorman handles owner requests. Everyone else goes to the kitchen. The doorman slows things down.
- **UUPS Proxy:** There is no doorman. Everyone goes straight to the kitchen (implementation). But the chef (implementation) knows how to change the restaurant's menu and hire a new chef. The key to the office is embedded in the chef's knowledge, not in the building.

The risk: if you hire a chef who **doesn't know how to hire the next chef**, you can never change chefs again. The restaurant is stuck forever.

---

## Part 1: How UUPS Differs from Transparent Proxy

### Transparent Proxy Architecture

```
User -> Proxy [admin check + fallback + upgradeTo()] -> Implementation [business logic only]
         ^                                                  ^
         |-- Contains upgrade logic                         |-- No upgrade awareness
         |-- Checks msg.sender on EVERY call
```

### UUPS Architecture

```
User -> Proxy [fallback ONLY] -> Implementation [business logic + upgradeTo()]
         ^                            ^
         |-- Ultra minimal            |-- Contains upgrade logic
         |-- No admin check           |-- Must include upgradeTo() in every version
         |-- Just delegatecall
```

### The Key Differences

| Aspect | Transparent Proxy | UUPS |
|--------|-------------------|------|
| Upgrade logic lives in | Proxy contract | Implementation contract |
| Admin check overhead | Every call (~2100 gas) | Only on upgrade calls |
| Proxy bytecode size | Larger (admin logic) | Minimal (just fallback) |
| Deploy cost | Higher | Lower |
| Bricking risk | Low (proxy always has upgrade) | **High** (forget upgradeTo = bricked) |
| Selector clash risk | Yes (proxy functions vs impl) | No (proxy has no functions) |

---

## Part 2: The Bricking Problem -- UUPS's Critical Danger

This is the most important concept to understand about UUPS:

```
Scenario: You deploy a UUPS proxy with ImplementationV1 (which has upgradeTo).
          You upgrade to ImplementationV2.
          But V2 forgot to include upgradeTo()!

Result: The proxy delegatecalls to V2 for everything.
        V2 has no upgradeTo function.
        There is NO way to change the implementation address.
        The proxy is permanently stuck on V2.
        Your protocol is bricked. Funds may be locked forever.
```

This is why UUPS implementations typically inherit from a base contract that guarantees `upgradeTo()` is always present:

```solidity
// If every version inherits from UUPSUpgradeable,
// upgradeTo() is always available
contract V1 is UUPSUpgradeable { ... }
contract V2 is UUPSUpgradeable { ... }  // Can't forget upgradeTo!
contract V3 is UUPSUpgradeable { ... }  // Always inherits it
```

---

## Part 3: From-Scratch Implementation

### The Ultra-Minimal UUPS Proxy

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title UUPSProxy
/// @notice The simplest possible UUPS proxy -- just fallback and delegatecall
/// @dev All upgrade logic lives in the implementation, not here
contract UUPSProxy {
    /// @dev EIP-1967 implementation storage slot
    bytes32 private constant IMPLEMENTATION_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    /// @param _implementation Address of the initial implementation
    /// @param _data Initialization calldata (passed to implementation via delegatecall)
    constructor(address _implementation, bytes memory _data) {
        // Store the implementation address
        assembly {
            sstore(IMPLEMENTATION_SLOT, _implementation)
        }

        // If initialization data was provided, delegatecall it
        if (_data.length > 0) {
            (bool success, bytes memory returnData) = _implementation.delegatecall(_data);
            if (!success) {
                assembly {
                    revert(add(returnData, 0x20), mload(returnData))
                }
            }
        }
    }

    /// @notice Forward everything to the implementation
    fallback() external payable {
        assembly {
            // Load implementation address
            let impl := sload(IMPLEMENTATION_SLOT)

            // Forward calldata
            calldatacopy(0, 0, calldatasize())

            // Delegatecall
            let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)

            // Forward return data
            returndatacopy(0, 0, returndatasize())

            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }

    receive() external payable {}
}
```

Notice how much simpler this is than the Transparent Proxy. No admin logic, no routing, no `upgradeTo()` on the proxy itself. Just `fallback -> delegatecall`.

### The UUPS Upgradeable Base Contract

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title UUPSUpgradeable
/// @notice Base contract that all UUPS implementations must inherit
/// @dev Provides the upgrade mechanism that writes to the proxy's storage
abstract contract UUPSUpgradeable {
    /// @dev EIP-1967 implementation storage slot (same as proxy)
    bytes32 private constant IMPLEMENTATION_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    event Upgraded(address indexed implementation);

    error NotAuthorized();
    error InvalidImplementation();
    error UpgradeCallFailed();

    /// @notice Upgrade to a new implementation
    /// @param newImplementation Address of the new implementation
    /// @dev This function is called ON THE IMPLEMENTATION via delegatecall from the proxy.
    ///      It writes to the PROXY's storage because of delegatecall context.
    function upgradeTo(address newImplementation) external virtual {
        _authorizeUpgrade(newImplementation);
        _upgradeToInternal(newImplementation);
    }

    /// @notice Upgrade and call an initialization function
    /// @param newImplementation Address of the new implementation
    /// @param data Calldata for initialization
    function upgradeToAndCall(
        address newImplementation,
        bytes memory data
    ) external payable virtual {
        _authorizeUpgrade(newImplementation);
        _upgradeToInternal(newImplementation);

        // Call initialization on the new implementation
        if (data.length > 0) {
            (bool success, bytes memory returnData) = newImplementation.delegatecall(data);
            if (!success) {
                assembly {
                    revert(add(returnData, 0x20), mload(returnData))
                }
            }
        }
    }

    /// @notice Override this to add access control to upgrades
    /// @dev This is where you check that msg.sender is the owner/admin
    function _authorizeUpgrade(address newImplementation) internal virtual;

    /// @notice Internal upgrade logic
    function _upgradeToInternal(address newImplementation) private {
        // Verify new implementation has code
        uint256 codeSize;
        assembly {
            codeSize := extcodesize(newImplementation)
        }
        if (codeSize == 0) revert InvalidImplementation();

        // Verify the new implementation is also UUPS-compatible
        // by checking it has the proxiableUUID function
        try UUPSUpgradeable(newImplementation).proxiableUUID() returns (bytes32 slot) {
            if (slot != IMPLEMENTATION_SLOT) revert InvalidImplementation();
        } catch {
            revert InvalidImplementation();
        }

        // Write new implementation to storage
        assembly {
            sstore(IMPLEMENTATION_SLOT, newImplementation)
        }
        emit Upgraded(newImplementation);
    }

    /// @notice Returns the storage slot used for the implementation address
    /// @dev EIP-1822 requires this for verification during upgrades
    ///      The new implementation must return the same slot
    function proxiableUUID() external pure virtual returns (bytes32) {
        return IMPLEMENTATION_SLOT;
    }
}
```

### The `proxiableUUID` Safety Check

EIP-1822 introduces `proxiableUUID()` as a safety mechanism:

```solidity
// During upgrade, the proxy (via delegatecall to current impl) checks:
try UUPSUpgradeable(newImplementation).proxiableUUID() returns (bytes32 slot) {
    if (slot != IMPLEMENTATION_SLOT) revert InvalidImplementation();
}
```

This ensures:
1. The new implementation IS a UUPS implementation (has `proxiableUUID`)
2. It uses the SAME storage slot for the implementation address
3. You can't accidentally upgrade to a non-UUPS contract (which would brick the proxy)

**The Thinking Process:** Without this check, you could upgrade to a contract that doesn't have `upgradeTo()`, bricking the proxy. The `proxiableUUID` call is a handshake: "Do you know how to be a UUPS implementation? Prove it by telling me which storage slot you use."

### Example Implementation Contracts

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title CounterV1 -- Initial UUPS implementation
contract CounterV1 is UUPSUpgradeable {
    // Initializable guard
    bool private _initialized;
    
    // State variables
    address public owner;
    uint256 public count;

    error AlreadyInitialized();
    error NotOwner();

    function initialize(address _owner) external {
        if (_initialized) revert AlreadyInitialized();
        _initialized = true;
        owner = _owner;
    }

    function increment() external {
        count += 1;
    }

    function getCount() external view returns (uint256) {
        return count;
    }

    /// @dev Only the owner can authorize upgrades
    function _authorizeUpgrade(address) internal view override {
        if (msg.sender != owner) revert NotOwner();
    }
}

/// @title CounterV2 -- Upgraded implementation with decrement
contract CounterV2 is UUPSUpgradeable {
    // MUST keep the same storage layout as V1
    bool private _initialized;
    address public owner;
    uint256 public count;
    
    // New variables appended at the end
    uint256 public decrementCount;

    error NotOwner();

    function increment() external {
        count += 1;
    }

    // New function in V2
    function decrement() external {
        require(count > 0, "Cannot go below zero");
        count -= 1;
        decrementCount += 1;
    }

    function getCount() external view returns (uint256) {
        return count;
    }

    /// @dev Only the owner can authorize upgrades
    function _authorizeUpgrade(address) internal view override {
        if (msg.sender != owner) revert NotOwner();
    }
}
```

### The Complete Deployment and Upgrade Flow

```solidity
// DEPLOYMENT:

// 1. Deploy V1 implementation
CounterV1 counterV1 = new CounterV1();

// 2. Deploy UUPS proxy with V1 and initialization data
bytes memory initData = abi.encodeCall(CounterV1.initialize, (ownerAddress));
UUPSProxy proxy = new UUPSProxy(address(counterV1), initData);

// 3. Interact through proxy
CounterV1(address(proxy)).increment();  // count = 1
CounterV1(address(proxy)).increment();  // count = 2

// UPGRADE:

// 4. Deploy V2 implementation
CounterV2 counterV2 = new CounterV2();

// 5. Upgrade (called through the proxy, executes V1's upgradeTo via delegatecall)
CounterV1(address(proxy)).upgradeTo(address(counterV2));
// This works because:
// - User calls proxy
// - Proxy fallback delegatecalls to V1.upgradeTo()
// - V1.upgradeTo() checks _authorizeUpgrade (msg.sender must be owner)
// - V1.upgradeTo() writes new impl address to proxy's IMPLEMENTATION_SLOT
// - Future calls go to V2

// 6. Use new functionality (state is preserved!)
CounterV2(address(proxy)).getCount();    // Returns 2 (preserved!)
CounterV2(address(proxy)).decrement();   // count = 1
```

---

## Part 4: Advanced UUPS Patterns

### Pattern 1: Upgrade with Reinitialization

When V2 needs to initialize new state variables:

```solidity
contract CounterV2 is UUPSUpgradeable {
    bool private _initialized;
    address public owner;
    uint256 public count;
    
    // New state
    uint256 public version;
    bool private _v2Initialized;

    function initializeV2() external {
        require(!_v2Initialized, "V2 already initialized");
        _v2Initialized = true;
        version = 2;
    }

    function _authorizeUpgrade(address) internal view override {
        require(msg.sender == owner);
    }
}

// Upgrade and initialize in one transaction:
CounterV1(address(proxy)).upgradeToAndCall(
    address(counterV2),
    abi.encodeCall(CounterV2.initializeV2, ())
);
```

### Pattern 2: Time-Locked Upgrades

```solidity
abstract contract TimelockUUPS is UUPSUpgradeable {
    uint256 public upgradeDelay = 2 days;
    address public pendingImplementation;
    uint256 public upgradeTimestamp;

    function proposeUpgrade(address newImpl) external {
        _authorizeUpgrade(newImpl);
        pendingImplementation = newImpl;
        upgradeTimestamp = block.timestamp + upgradeDelay;
    }

    function executeUpgrade() external {
        require(pendingImplementation != address(0), "No pending upgrade");
        require(block.timestamp >= upgradeTimestamp, "Too early");
        
        address newImpl = pendingImplementation;
        pendingImplementation = address(0);
        
        // Write to EIP-1967 slot
        bytes32 slot = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;
        assembly {
            sstore(slot, newImpl)
        }
    }
}
```

---

## Part 5: Why UUPS Is Preferred for Gas Efficiency

Let's compare the gas cost of a regular function call through each proxy type:

```
Transparent Proxy:
  1. Load admin from storage (SLOAD)        ~2100 gas
  2. Compare msg.sender with admin           ~3 gas
  3. Load implementation from storage        ~2100 gas
  4. Copy calldata                           ~variable
  5. Delegatecall                            ~variable
  6. Copy return data                        ~variable
  Total overhead: ~4200 gas + delegatecall

UUPS Proxy:
  1. Load implementation from storage        ~2100 gas
  2. Copy calldata                           ~variable
  3. Delegatecall                            ~variable
  4. Copy return data                        ~variable
  Total overhead: ~2100 gas + delegatecall

Savings: ~2100 gas per call (the admin check is eliminated)
```

For a protocol doing 10,000 calls per day at 30 gwei gas price: ~2100 * 10,000 * 30 = 630,000,000 gwei = 0.63 ETH per day saved.

---

## Connecting to the Codebase

The Diamond pattern (this repository) shares concepts with UUPS:

- **Upgrade logic in the implementation:** The Diamond's `DiamondCutFacet` is analogous to UUPS's `upgradeTo()`. The upgrade capability lives in a facet (implementation), not the Diamond (proxy) itself.
- **Bricking risk:** If the `DiamondCutFacet` is removed and no replacement is added, the Diamond is bricked -- just like UUPS without `upgradeTo()`.
- **Minimal proxy:** The `Diamond.sol` proxy is relatively minimal -- constructor + fallback + one immutable function. The heavy lifting is in `LibDiamond.sol`, which runs via delegatecall.
- **Access control:** Both UUPS and Diamond use owner checks for upgrade authorization. Diamond uses `LibDiamond.enforceIsContractOwner()`.

---

## Common Mistakes / Pitfalls

1. **Forgetting to inherit UUPSUpgradeable in a new version.** If V2 doesn't have `upgradeTo()`, the proxy is permanently bricked.

2. **Not implementing `_authorizeUpgrade` properly.** An empty `_authorizeUpgrade` lets anyone upgrade -- attackers can replace your implementation with a malicious one.

3. **Calling `upgradeTo` on the implementation directly** (not through the proxy). This changes the implementation's own storage, not the proxy's. The proxy is unaffected.

4. **Not verifying the new implementation with `proxiableUUID`.** Without this check, you could accidentally upgrade to a non-UUPS contract.

5. **Removing upgrade capability intentionally but forgetting it can't be undone.** Some protocols want to "freeze" upgrades. With UUPS, upgrading to an implementation without `upgradeTo()` is permanent and irreversible.

6. **Storage layout changes between versions.** Same rules as Transparent Proxy: only append new variables, never reorder or remove.

---

## Key Takeaways

1. UUPS moves upgrade logic from the proxy to the implementation. The proxy becomes ultra-minimal (just fallback + delegatecall).

2. This saves ~2100 gas per call by eliminating the admin check on every call.

3. The critical danger: if an implementation doesn't include `upgradeTo()`, the proxy is permanently bricked. Always inherit from a UUPS base contract.

4. `proxiableUUID()` is a safety handshake that verifies the new implementation is UUPS-compatible before upgrading.

5. The Diamond pattern extends UUPS's "upgrade logic in implementation" idea further: instead of one implementation with upgrade logic, there are many facets, and one specific facet (`DiamondCutFacet`) handles upgrades.

---

## What's Next

In [Chapter 07](./07-minimal-proxy-clones.md), we'll look at the lightest proxy pattern of all: Minimal Proxies (EIP-1167), also called Clones. These are 45-byte contracts that can't be upgraded but are incredibly cheap to deploy -- perfect for factory patterns.
