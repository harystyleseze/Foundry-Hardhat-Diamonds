# 07 - Minimal Proxies and Clones (EIP-1167) -- Cheap Contract Deployment

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 06 - UUPS Proxy](./06-uups-proxy.md)
> **Goal:** Understand EIP-1167 Minimal Proxies, their bytecode, and when to use them

---

## Why Does This Exist?

Imagine you're building a protocol where every user gets their own vault contract. If you deploy a full contract for each user, it costs ~500,000+ gas per deployment. With 10,000 users, that's 5 billion gas just for deployments.

EIP-1167 Minimal Proxies (Clones) solve this by deploying a **tiny 45-byte contract** that just delegatecalls to a shared implementation. Deploying a clone costs ~40,000 gas -- about 10x cheaper than a full deployment.

The trade-off: clones are **not upgradeable**. The implementation address is baked into the bytecode. Once deployed, a clone always points to the same implementation.

---

## The Mental Model

Think of a printing press:
- The **original document** (implementation) contains all the content
- **Photocopies** (clones) are cheap to make but always refer to the same original
- Each photocopy has its own **sticky notes** (storage) added by whoever uses it
- You can't change what the photocopy says (not upgradeable)
- But it's much cheaper than rewriting the original document each time

---

## Part 1: The 45-Byte Runtime Bytecode

A Minimal Proxy's entire runtime bytecode is exactly 45 bytes. Let's decode it:

```
3d602d80600a3d3981f3363d3d373d3d3d363d73bebebebebebebebebebebebebebebebebebebebe5af43d82803e903d91602b57fd5bf3
```

This breaks into two parts:

### Part A: Creation Code (first 10 bytes)

```
3d602d80600a3d3981f3
```

This is the constructor bytecode that returns the runtime code.

### Part B: Runtime Code (remaining 45 bytes)

```
363d3d373d3d3d363d73bebebebebebebebebebebebebebebebebebebebe5af43d82803e903d91602b57fd5bf3
```

Where `bebebebebebebebebebebebebebebebebebebebe` is replaced with the actual implementation address (20 bytes).

### Byte-by-Byte Decoding of the Runtime Code

```
// STEP 1: Copy calldata to memory
36          CALLDATASIZE        // Push calldata size to stack
3d          RETURNDATASIZE      // Push 0 (no previous call, so returndata = 0)
3d          RETURNDATASIZE      // Push 0 again
37          CALLDATACOPY        // calldatacopy(0, 0, calldatasize)
                                // Copy all calldata to memory at position 0

// STEP 2: Prepare delegatecall arguments
3d          RETURNDATASIZE      // Push 0 (output offset = 0)
3d          RETURNDATASIZE      // Push 0 (output size = 0)
3d          RETURNDATASIZE      // Push 0 (input offset = 0)
36          CALLDATASIZE        // Push calldata size (input size)
3d          RETURNDATASIZE      // Push 0 (value = 0, not used in delegatecall)

// STEP 3: Push the implementation address (20 bytes)
73bebebebe...bebebe             // PUSH20 <implementation_address>

// STEP 4: Execute delegatecall
5a          GAS                 // Push remaining gas
f4          DELEGATECALL        // delegatecall(gas, addr, inOffset, inLen, outOffset, outLen)

// STEP 5: Copy return data
3d          RETURNDATASIZE      // Push return data size
82          DUP3                // Push 0 (from earlier stack)
80          DUP1                // Push 0 again
3e          RETURNDATACOPY      // returndatacopy(0, 0, returndatasize)

// STEP 6: Check result and return or revert
90          SWAP1               // Bring delegatecall result to top
3d          RETURNDATASIZE      // Push return data size
91          SWAP2               // Rearrange stack
602b        PUSH1 0x2b          // Push jump destination (success path)
57          JUMPI               // Jump if delegatecall succeeded

// If delegatecall failed:
fd          REVERT              // revert(0, returndatasize)

// If delegatecall succeeded:
5b          JUMPDEST            // Jump target for success
f3          RETURN              // return(0, returndatasize)
```

**The Thinking Process:** Why use `RETURNDATASIZE` to push 0 instead of `PUSH1 0x00`? Because `RETURNDATASIZE` costs 2 gas while `PUSH1 0x00` costs 3 gas. At the start of execution (no prior calls), `RETURNDATASIZE` returns 0. This is a classic gas optimization trick in minimal bytecode.

### What This Is Equivalent To

The 45 bytes implement the exact same logic as:

```solidity
fallback() external payable {
    assembly {
        calldatacopy(0, 0, calldatasize())
        let result := delegatecall(gas(), IMPLEMENTATION, 0, calldatasize(), 0, 0)
        returndatacopy(0, 0, returndatasize())
        switch result
        case 0 { revert(0, returndatasize()) }
        default { return(0, returndatasize()) }
    }
}
```

But in raw bytecode, not Solidity. This is the most gas-efficient possible proxy.

---

## Part 2: Why Clones Are Not Upgradeable

The implementation address is literally **embedded in the bytecode**:

```
...73bebebebebebebebebebebebebebebebebebebebe5af4...
   ^^                                        ^^^^
   PUSH20                                    GAS + DELEGATECALL
         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
         Implementation address (hardcoded)
```

There's no `SLOAD` -- the address isn't read from storage. It's part of the code itself. And since contract code is immutable after deployment, the implementation address can never change.

**Comparison:**
- **Transparent/UUPS Proxy:** `let impl := sload(IMPLEMENTATION_SLOT)` -- reads address from storage (changeable)
- **Minimal Proxy:** `PUSH20 0xIMPL_ADDRESS` -- address is in the bytecode (immutable)

---

## Part 3: From-Scratch Clone Factory

### The Factory Contract

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title CloneFactory
/// @notice Deploys minimal proxy clones of an implementation contract
contract CloneFactory {
    event CloneCreated(address indexed clone, address indexed implementation);

    error CreateFailed();

    /// @notice Deploy a clone using CREATE
    /// @param implementation Address of the implementation to clone
    /// @return clone Address of the deployed clone
    function createClone(address implementation) external returns (address clone) {
        clone = _deployClone(implementation);
        emit CloneCreated(clone, implementation);
    }

    /// @notice Deploy a clone using CREATE2 (deterministic address)
    /// @param implementation Address of the implementation to clone
    /// @param salt A unique salt for deterministic addressing
    /// @return clone Address of the deployed clone
    function createCloneDeterministic(
        address implementation,
        bytes32 salt
    ) external returns (address clone) {
        clone = _deployCloneDeterministic(implementation, salt);
        emit CloneCreated(clone, implementation);
    }

    /// @notice Predict the address of a CREATE2 clone before deployment
    /// @param implementation The implementation address
    /// @param salt The salt that will be used
    /// @return predicted The predicted clone address
    function predictCloneAddress(
        address implementation,
        bytes32 salt
    ) external view returns (address predicted) {
        bytes32 bytecodeHash = keccak256(_getCloneBytecode(implementation));
        predicted = address(uint160(uint256(keccak256(
            abi.encodePacked(bytes1(0xff), address(this), salt, bytecodeHash)
        ))));
    }

    // ============ Internal ============

    function _deployClone(address implementation) internal returns (address clone) {
        bytes memory bytecode = _getCloneBytecode(implementation);
        assembly {
            clone := create(0, add(bytecode, 0x20), mload(bytecode))
        }
        if (clone == address(0)) revert CreateFailed();
    }

    function _deployCloneDeterministic(
        address implementation,
        bytes32 salt
    ) internal returns (address clone) {
        bytes memory bytecode = _getCloneBytecode(implementation);
        assembly {
            clone := create2(0, add(bytecode, 0x20), mload(bytecode), salt)
        }
        if (clone == address(0)) revert CreateFailed();
    }

    /// @notice Construct the EIP-1167 minimal proxy creation bytecode
    function _getCloneBytecode(
        address implementation
    ) internal pure returns (bytes memory) {
        return abi.encodePacked(
            // Creation code (deploys the runtime code)
            hex"3d602d80600a3d3981f3",
            // Runtime code (the actual proxy logic)
            hex"363d3d373d3d3d363d73",
            implementation,
            hex"5af43d82803e903d91602b57fd5bf3"
        );
    }
}
```

### The Implementation and Clone Usage

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title Vault
/// @notice A simple vault that each user gets a clone of
/// @dev This is the "master" implementation -- clones delegatecall to this
contract Vault {
    address public owner;
    bool private _initialized;

    error AlreadyInitialized();
    error NotOwner();

    /// @notice Initialize the vault (replaces constructor for clones)
    /// @dev Must be called immediately after clone deployment
    function initialize(address _owner) external {
        if (_initialized) revert AlreadyInitialized();
        _initialized = true;
        owner = _owner;
    }

    /// @notice Deposit ETH into the vault
    function deposit() external payable {
        // ETH is received and held by the CLONE (not the implementation)
    }

    /// @notice Withdraw all ETH from the vault
    function withdraw() external {
        if (msg.sender != owner) revert NotOwner();
        uint256 balance = address(this).balance;
        (bool success, ) = owner.call{value: balance}("");
        require(success, "Transfer failed");
    }

    /// @notice Get the vault balance
    function getBalance() external view returns (uint256) {
        return address(this).balance;
    }

    receive() external payable {}
}

/// @title VaultFactory
/// @notice Creates personal vaults for users using minimal proxy clones
contract VaultFactory {
    address public immutable vaultImplementation;
    mapping(address => address) public userVaults;

    event VaultCreated(address indexed user, address indexed vault);
    error VaultAlreadyExists();

    constructor() {
        // Deploy the master implementation once
        vaultImplementation = address(new Vault());
    }

    /// @notice Create a personal vault for the caller
    function createVault() external returns (address vault) {
        if (userVaults[msg.sender] != address(0)) revert VaultAlreadyExists();

        // Deploy a minimal proxy clone
        vault = _clone(vaultImplementation);

        // Initialize the clone (sets owner to caller)
        Vault(payable(vault)).initialize(msg.sender);

        userVaults[msg.sender] = vault;
        emit VaultCreated(msg.sender, vault);
    }

    /// @notice Create a vault with a deterministic address
    function createVaultDeterministic(bytes32 salt) external returns (address vault) {
        if (userVaults[msg.sender] != address(0)) revert VaultAlreadyExists();

        vault = _cloneDeterministic(vaultImplementation, salt);
        Vault(payable(vault)).initialize(msg.sender);

        userVaults[msg.sender] = vault;
        emit VaultCreated(msg.sender, vault);
    }

    function _clone(address impl) internal returns (address clone) {
        assembly {
            // Load free memory pointer
            let ptr := mload(0x40)
            
            // Write creation code
            mstore(ptr, 0x3d602d80600a3d3981f3363d3d373d3d3d363d73000000000000000000000000)
            mstore(add(ptr, 0x14), shl(96, impl))
            mstore(add(ptr, 0x28), 0x5af43d82803e903d91602b57fd5bf30000000000000000000000000000000000)
            
            // Deploy
            clone := create(0, ptr, 0x37)
        }
        require(clone != address(0), "Clone deploy failed");
    }

    function _cloneDeterministic(address impl, bytes32 salt) internal returns (address clone) {
        assembly {
            let ptr := mload(0x40)
            mstore(ptr, 0x3d602d80600a3d3981f3363d3d373d3d3d363d73000000000000000000000000)
            mstore(add(ptr, 0x14), shl(96, impl))
            mstore(add(ptr, 0x28), 0x5af43d82803e903d91602b57fd5bf30000000000000000000000000000000000)
            clone := create2(0, ptr, 0x37, salt)
        }
        require(clone != address(0), "Clone deploy failed");
    }
}
```

---

## Part 4: CREATE vs CREATE2 -- Deterministic Addresses

### CREATE (Normal Deployment)

```
address = keccak256(rlp([sender, nonce]))[12:]
```

The address depends on the deployer's nonce (transaction count). You can't predict the address in advance without knowing the exact nonce at deployment time.

### CREATE2 (Deterministic Deployment)

```
address = keccak256(0xff ++ sender ++ salt ++ keccak256(bytecode))[12:]
```

The address depends on:
- The factory address (fixed)
- A salt you choose (controllable)
- The bytecode being deployed (deterministic from implementation address)

This means you can **compute the clone address before deployment**:

```solidity
// Compute what the address WILL be, without deploying
function predictAddress(address impl, bytes32 salt) public view returns (address) {
    bytes32 bytecodeHash = keccak256(
        abi.encodePacked(
            hex"3d602d80600a3d3981f3363d3d373d3d3d363d73",
            impl,
            hex"5af43d82803e903d91602b57fd5bf3"
        )
    );
    return address(uint160(uint256(keccak256(
        abi.encodePacked(hex"ff", address(this), salt, bytecodeHash)
    ))));
}
```

**Use cases for deterministic addresses:**
- Allow users to send ETH to their vault address before the vault is deployed
- Cross-chain deployments at the same address
- Counterfactual instantiation (compute address, use it, deploy later)

---

## Part 5: The Initialization Pattern for Clones

Since clones don't run constructors (they share the implementation's bytecode, not its constructor), initialization must be explicit:

```solidity
// WRONG: Constructor sets state on the IMPLEMENTATION, not the clone
contract BadVault {
    address public owner;
    constructor(address _owner) {
        owner = _owner;  // This sets owner on the implementation's storage!
        // Clones will have owner = address(0)
    }
}

// RIGHT: Explicit initializer
contract GoodVault {
    address public owner;
    bool private _initialized;

    function initialize(address _owner) external {
        require(!_initialized);
        _initialized = true;
        owner = _owner;  // Sets owner on the CLONE's storage (via delegatecall)
    }
}
```

**Critical timing:** The `initialize()` call must happen in the same transaction as clone deployment, or between the clone deployment and any user interaction. If there's a gap, an attacker could front-run and call `initialize()` with their own address.

```solidity
// SAFE: Deploy and initialize atomically
function createVault() external returns (address vault) {
    vault = _clone(implementation);
    Vault(vault).initialize(msg.sender);  // Same transaction!
}
```

---

## Part 6: When to Use Which Proxy Pattern

| Scenario | Best Pattern | Why |
|----------|-------------|-----|
| Protocol with 1 upgradeable contract | UUPS | Gas efficient, standard |
| Protocol needing admin-controlled upgrades | Transparent | Clear admin/user separation |
| Factory deploying many identical instances | **Minimal Proxy (Clone)** | 10x cheaper deployment |
| Large protocol exceeding 24KB limit | Diamond | Multi-facet architecture |
| NFT marketplace with per-collection contracts | Clone | Each collection is a cheap clone |
| DeFi vaults (one per user) | Clone | Thousands of identical vaults |
| Protocol that should NEVER be upgraded | Clone or regular contract | Immutability is a feature |

---

## Part 7: Gas Comparison

```
Full contract deployment:     ~500,000 - 2,000,000 gas (depends on code size)
Transparent Proxy deployment: ~400,000 gas
UUPS Proxy deployment:        ~200,000 gas
Minimal Proxy (Clone):        ~40,000 gas

Per-call overhead:
Full contract:                0 gas (no proxy overhead)
Transparent Proxy:            ~4,200 gas (admin check + sload + delegatecall)
UUPS Proxy:                   ~2,100 gas (sload + delegatecall)
Minimal Proxy:                ~2,600 gas (delegatecall, impl is in bytecode but still costs)
```

---

## Connecting to the Codebase

This repository uses the Diamond pattern, not Minimal Proxies. However, understanding clones helps contrast the patterns:

- **Clones:** One implementation, many proxies, NOT upgradeable, very cheap
- **Diamond:** One proxy, many implementations (facets), fully upgradeable, more expensive but more powerful

If the Diamond pattern is a Swiss Army knife, Minimal Proxies are paper clips -- simple, cheap, and perfect for one job.

---

## Common Mistakes / Pitfalls

1. **Forgetting to initialize the clone.** Clones start with empty storage. Without initialization, `owner` is `address(0)` and functions requiring ownership are uncallable.

2. **Not initializing atomically.** Deploying the clone in one transaction and initializing in another creates a window for front-running attacks.

3. **Assuming clones are upgradeable.** They are NOT. The implementation address is in the bytecode and cannot change.

4. **Using a constructor in the implementation.** Constructors set state on the implementation's storage, which clones share bytecode with but have separate storage. Use `initialize()` instead.

5. **Self-destructing the implementation.** If the implementation contract is `selfdestruct`'d, all clones break permanently. The bytecode they delegatecall to no longer exists.

6. **Deploying duplicate CREATE2 clones.** CREATE2 with the same salt and bytecode will revert if the address already has code. Use different salts or check before deploying.

---

## Key Takeaways

1. EIP-1167 Minimal Proxies are 45-byte contracts that delegatecall to a hardcoded implementation address. They cost ~40,000 gas to deploy (10x cheaper than full contracts).

2. Clones are NOT upgradeable. The implementation address is baked into the bytecode.

3. Use clones for factory patterns where many identical instances are needed (vaults, NFT collections, escrows).

4. Always initialize clones atomically (in the same transaction as deployment) to prevent front-running.

5. CREATE2 enables deterministic clone addresses -- you can compute the address before deployment.

6. The runtime bytecode uses tricks like `RETURNDATASIZE` instead of `PUSH1 0x00` to save gas -- every byte matters in minimal bytecode.

---

## What's Next

We've now covered all the major proxy patterns: Transparent (EIP-1967), UUPS (EIP-1822), and Minimal Proxy (EIP-1167). In [Chapter 08](./08-diamond-standard-concepts.md), we'll explore the most powerful proxy pattern of all: the Diamond Standard (EIP-2535). Unlike other proxies that point to ONE implementation, Diamonds can point to MANY implementations (facets) simultaneously, enabling modular, infinitely extensible contract architectures.
