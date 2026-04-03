# 01 - The EVM Mental Model: Storage, Memory, and Execution Contexts

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** Basic Solidity syntax (variables, functions, contracts)
> **Goal:** Build the mental model that every proxy pattern depends on

---

## Why Does This Exist?

Every single proxy bug -- every storage collision, every bricked upgrade, every silent data corruption -- traces back to one root cause: **a misunderstanding of how the EVM stores and executes data**.

Before you write a single line of proxy code, you need to understand three things:
1. How the EVM sees your contract (hint: it's just bytecode at an address)
2. How state variables actually get stored (hint: numbered slots, not named variables)
3. How execution context works (hint: `msg.sender` and `address(this)` are not always what you think)

If you understand these three things deeply, proxy patterns stop being magic and become obvious engineering choices.

---

## The Mental Model

Think of a smart contract as a **rented office in a skyscraper**.

- The **building** is the Ethereum blockchain
- Each **floor** is an address (0x...)
- Your **office** has two things: a **filing cabinet** (storage) and a **set of instructions** (bytecode)
- The filing cabinet has exactly **2^256 drawers** (slots), each holding 32 bytes
- When someone calls your contract, the EVM opens your instruction manual and follows it, reading from and writing to YOUR filing cabinet

This analogy will become critical when we discuss `delegatecall` in Chapter 03 -- where one office follows another office's instructions but uses its **own** filing cabinet.

---

## Part 1: How the EVM Sees a Contract

When you deploy a Solidity contract, the compiler produces **bytecode** -- raw machine instructions for the EVM. This bytecode gets stored at a specific address on the blockchain.

A contract on Ethereum is fundamentally just two things:

```
Address: 0x1234...abcd
  |
  |-- Code: [bytecode -- the compiled instructions]
  |-- Storage: [2^256 slots, each 32 bytes, all initialized to zero]
  |-- Balance: [amount of ETH held]
```

There are no "variable names" at the EVM level. There is no "struct" or "mapping" in storage. There are only **numbered slots** (0, 1, 2, ...) that hold 32-byte values.

### Key Insight

Solidity's type system (uint256, address, mapping, struct) is a **compiler abstraction**. The EVM only understands slots and bytes. Understanding this gap between Solidity-the-language and EVM-the-machine is what separates proxy engineers from proxy victims.

---

## Part 2: Storage Layout -- The Foundation of Everything

### 2.1 Sequential Slot Assignment

When you declare state variables in Solidity, the compiler assigns them to **sequential storage slots** starting from slot 0:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract StorageExample {
    uint256 public value1;     // Slot 0
    uint256 public value2;     // Slot 1
    address public owner;      // Slot 2
    bool public isActive;      // Slot 2 (packed with owner -- both fit in 32 bytes)
    uint256 public value3;     // Slot 3
}
```

**Rules:**
- Each slot is 32 bytes (256 bits)
- Variables are assigned sequentially starting from slot 0
- Small variables (address = 20 bytes, bool = 1 byte) can be **packed** into the same slot
- A new slot starts when the next variable doesn't fit in the remaining space

### 2.2 Verifying Storage Slots with Assembly

You don't have to trust the compiler -- you can read and write raw storage slots:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract StorageInspector {
    uint256 public myNumber;    // Slot 0
    address public myAddress;   // Slot 1

    // Read any storage slot directly
    function readSlot(uint256 slot) public view returns (bytes32 value) {
        assembly {
            value := sload(slot)
        }
    }

    // Write to any storage slot directly
    function writeSlot(uint256 slot, bytes32 value) public {
        assembly {
            sstore(slot, value)
        }
    }

    function demonstrate() public {
        myNumber = 42;
        myAddress = msg.sender;

        // These two calls return the same value:
        // readSlot(0) == bytes32(uint256(42))
        // readSlot(1) == bytes32(uint256(uint160(msg.sender)))
    }
}
```

**The Thinking Process:** When you call `readSlot(0)`, the EVM executes `sload(0)` -- it goes to storage slot 0 and returns whatever 32 bytes are there. When you set `myNumber = 42`, Solidity compiles that to `sstore(0, 42)`. The variable name `myNumber` exists only in Solidity source code -- by the time the EVM runs, it's just "slot 0".

### 2.3 How Mappings Are Stored

Mappings are where storage gets interesting. A mapping cannot use sequential slots because the key space is potentially infinite. Instead, Solidity uses a hash-based scheme:

```
Storage slot for mapping[key] = keccak256(key . slot)
```

Where `.` means concatenation and `slot` is the mapping's declared position.

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract MappingStorage {
    uint256 public count;                        // Slot 0
    mapping(address => uint256) public balances;  // Slot 1 (but the slot itself is empty!)

    function getBalanceSlot(address user) public pure returns (bytes32) {
        // The actual storage location for balances[user] is:
        // keccak256(abi.encode(user, 1))
        //                          ^-- 1 is the slot of the mapping declaration
        return keccak256(abi.encode(user, uint256(1)));
    }

    function readBalance(address user) public view returns (uint256 value) {
        bytes32 slot = keccak256(abi.encode(user, uint256(1)));
        assembly {
            value := sload(slot)
        }
    }
}
```

**The Thinking Process:** Why hash-based? Because mappings have an arbitrary number of keys. You can't reserve sequential slots for them. By hashing `(key, slot_number)`, Solidity generates a unique storage location for each key that's virtually guaranteed not to collide with any sequential slot. The mapping's declared slot (1 in this case) is empty -- it's just used as part of the hash.

### 2.4 How Dynamic Arrays Are Stored

Dynamic arrays use yet another scheme:

```
array.length is stored at: slot (the declared slot)
array[i] is stored at: keccak256(slot) + i
```

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract ArrayStorage {
    uint256 public x;             // Slot 0
    uint256[] public myArray;     // Slot 1 holds the length
                                  // Elements start at keccak256(1)

    function getElementSlot(uint256 index) public pure returns (bytes32) {
        // Element slot = keccak256(array_slot) + index
        return bytes32(uint256(keccak256(abi.encode(uint256(1)))) + index);
    }
}
```

### 2.5 How Structs Are Stored

Structs occupy consecutive slots starting from their base position:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract StructStorage {
    struct UserInfo {
        uint256 id;        // base + 0
        address wallet;    // base + 1
        uint256 balance;   // base + 2
    }

    UserInfo public user;  // Starts at slot 0
    // user.id      -> Slot 0
    // user.wallet  -> Slot 1
    // user.balance -> Slot 2

    uint256 public nextVar; // Slot 3
}
```

### 2.6 Nested Mappings

```
mapping(address => mapping(uint256 => bool)) permissions;
// Slot for permissions[addr][id] = keccak256(id . keccak256(addr . slot))
```

Each nesting level adds another hash. This is critical for understanding Diamond Storage later.

---

## Part 3: Memory Regions -- storage vs memory vs calldata vs stack

The EVM has four distinct data locations:

| Location | Persistent? | Cost | Use Case |
|----------|-------------|------|----------|
| **Storage** | Yes (on-chain) | Expensive (~20,000 gas write, ~2,100 gas read) | State variables, permanent data |
| **Memory** | No (cleared per call) | Cheap (linear cost) | Temporary variables, function parameters |
| **Calldata** | No (read-only) | Cheapest | External function inputs |
| **Stack** | No (per operation) | Minimal | Local value types, computation |

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract DataLocations {
    // STORAGE: persists between function calls and transactions
    uint256 public storedValue;
    mapping(address => uint256) public balances;

    // CALLDATA: read-only input, cheapest for external function params
    function processData(bytes calldata data) external pure returns (bytes32) {
        return keccak256(data);
    }

    // MEMORY: temporary, writeable, cleared after function returns
    function buildArray() public pure returns (uint256[] memory) {
        uint256[] memory temp = new uint256[](3);
        temp[0] = 1;
        temp[1] = 2;
        temp[2] = 3;
        return temp;  // returned to caller, then memory is freed
    }

    // STACK: local value types live here (up to 16 deep)
    function calculate(uint256 a, uint256 b) public pure returns (uint256) {
        uint256 result = a + b;  // 'result', 'a', 'b' are on the stack
        return result;
    }
}
```

**Why This Matters for Proxies:**
- **Storage** is shared across delegatecall boundaries (Chapter 03). When contract A delegatecalls contract B, B's code reads and writes A's storage.
- **Memory** is NOT shared. Each call frame has its own memory.
- **Calldata** is forwarded during proxying -- the proxy must copy calldata and send it to the implementation.

---

## Part 4: Execution Context -- The Variables That Define "Who Am I?"

When a function executes, several global variables define the execution context:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract ExecutionContext {
    function whoAmI() public view returns (
        address sender,          // Who called this function
        address self,            // This contract's address
        uint256 value,           // ETH sent with this call
        bytes4 selector,         // Function selector being called
        uint256 gasRemaining     // Gas left
    ) {
        sender = msg.sender;     // The immediate caller
        self = address(this);    // This contract's own address
        value = msg.value;       // ETH attached to this call
        selector = msg.sig;      // First 4 bytes of calldata
        gasRemaining = gasleft();
    }
}
```

### The Critical Question: What Changes During delegatecall?

This is the single most important table for understanding proxies:

| Global Variable | Regular `call` | `delegatecall` |
|----------------|----------------|----------------|
| `msg.sender` | Caller's address | **Preserved** (original caller) |
| `msg.value` | Value sent | **Preserved** |
| `address(this)` | Callee's address | **Caller's address** |
| Storage | Callee's storage | **Caller's storage** |
| Code | Callee's code | Callee's code |
| `msg.sig` | Callee's function selector | Callee's function selector |

**The Thinking Process:** When contract A delegatecalls contract B:
- B's code runs, but...
- `msg.sender` is still whoever called A (not A itself)
- `address(this)` returns A's address (not B's)
- Storage reads/writes go to A's storage (not B's)

This is the ENTIRE foundation of the proxy pattern. The proxy (A) borrows the implementation's (B) code but keeps its own identity and storage.

---

## Part 5: Why Storage Layout Is the Root Cause of Proxy Bugs

Now you can see why storage layout matters so much. Consider this scenario:

```solidity
// The proxy contract has:
// Slot 0: address implementation
// Slot 1: address admin

// The implementation contract has:
// Slot 0: uint256 totalSupply    <-- COLLISION with 'implementation' address!
// Slot 1: address owner          <-- COLLISION with 'admin' address!
```

When the proxy delegatecalls the implementation:
- The implementation thinks slot 0 is `totalSupply`
- But slot 0 actually contains the `implementation` address
- Writing to `totalSupply` **overwrites the implementation address**
- The proxy is now bricked

This is called a **storage collision**, and it's the most common and most dangerous proxy bug. Every proxy pattern we'll study (EIP-1967, UUPS, Diamond) has a different strategy for preventing this exact problem.

### Storage Collision Example

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

// DANGEROUS: This is what NOT to do
contract NaiveProxy {
    address public implementation;  // Slot 0
    address public admin;           // Slot 1

    fallback() external payable {
        // delegatecall to implementation...
        // Implementation's slot 0 variable will overwrite 'implementation'!
    }
}

contract NaiveImplementation {
    uint256 public totalSupply;  // Slot 0 -- COLLIDES with proxy's implementation!

    function mint(uint256 amount) external {
        totalSupply += amount;   // This writes to slot 0
        // But in delegatecall context, slot 0 is the proxy's 'implementation' address
        // totalSupply += amount actually corrupts the implementation address!
    }
}
```

**Solution Preview:** EIP-1967 solves this by storing the implementation address at a pseudo-random slot (`keccak256('eip1967.proxy.implementation') - 1`), far from any sequential slot the implementation might use. Diamond Storage uses the same principle with `keccak256("diamond.standard.diamond.storage")`.

---

## Part 6: Putting It All Together -- The Protocol Engineer's Checklist

Before implementing any proxy pattern, a protocol engineer asks:

1. **Where is each state variable stored?** Map out the exact slot numbers.
2. **Can any proxy variable collide with any implementation variable?** Check for overlapping slots.
3. **What happens to execution context during delegatecall?** Verify that `msg.sender`, `address(this)`, and storage all behave as expected.
4. **Are there any assembly operations that bypass Solidity's safety checks?** Understand every `sload` and `sstore`.

---

## Common Mistakes / Pitfalls

1. **Assuming variable names matter at the EVM level.** They don't. Only slot numbers matter.
2. **Forgetting that bool and address pack into the same slot.** This can cause unexpected collisions when proxy and implementation have different packing.
3. **Not accounting for inheritance.** Base contract variables occupy slots before derived contract variables. Changing inheritance order changes slot assignments.
4. **Thinking `memory` persists between calls.** It doesn't. Only `storage` persists.
5. **Ignoring that mappings and dynamic arrays use hashed slots.** These are scattered across the 2^256 address space, which is actually what makes Diamond Storage work.

---

## Key Takeaways

1. The EVM sees contracts as bytecode + a 2^256-slot key-value store. Variable names don't exist at runtime.
2. State variables are assigned to sequential slots (0, 1, 2...). Mappings use `keccak256(key, slot)`. Dynamic arrays use `keccak256(slot) + index`.
3. Storage is persistent and expensive. Memory is temporary and cheap. Calldata is read-only and cheapest.
4. During `delegatecall`, the callee's code runs but uses the caller's storage and preserves `msg.sender` and `address(this)`.
5. Storage collisions between proxy and implementation contracts are the #1 source of proxy bugs. Every proxy pattern is ultimately a strategy for preventing collisions.

---

## What's Next

In [Chapter 02](./02-function-selectors-and-calldata.md), we'll explore how the EVM routes function calls using selectors -- the 4-byte identifiers that make Diamond proxies possible. You'll learn that function names don't exist in bytecode, and every call is just raw bytes being dispatched.
