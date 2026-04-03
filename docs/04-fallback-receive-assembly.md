# 04 - Fallback Functions, Receive, and Inline Assembly for Proxy Patterns

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** [Chapter 03 - delegatecall Deep Dive](./03-delegatecall-deep-dive.md)
> **Goal:** Master the fallback/receive mechanics and Yul assembly that proxies rely on

---

## Why Does This Exist?

Proxy contracts work because of a seemingly simple trick: when you call a function that doesn't exist on a contract, the EVM doesn't just revert -- it calls the `fallback()` function. A proxy defines NO regular functions (or very few). Every call hits the fallback, which then forwards the call to the implementation via `delegatecall`.

But the fallback function in a production proxy isn't written in high-level Solidity. It's written in **inline assembly (Yul)** for gas efficiency. To understand and write proxy contracts, you need to understand both the fallback/receive mechanics and the assembly opcodes used inside them.

---

## The Mental Model

Think of the fallback function as a **receptionist at a building entrance**. The building (contract) has offices (functions) for specific departments. When someone arrives asking for a department that doesn't exist in THIS building:

- The receptionist (fallback) catches them
- Looks up where that department actually is (selector lookup)
- Escorts them to the right building (delegatecall to implementation)
- Brings back whatever answer they got (return data forwarding)

The `receive()` function is a **specialized receptionist** who only handles people bringing money (ETH) without asking for any specific department (empty calldata).

---

## Part 1: The fallback/receive Decision Tree

When the EVM receives a call to a contract, it follows this exact decision tree:

```
Incoming call to contract
    |
    +-- Does msg.data have content? (calldata length > 0)
    |   |
    |   +-- YES: Does the selector match a function?
    |   |   |
    |   |   +-- YES -> Execute that function
    |   |   |
    |   |   +-- NO -> Call fallback() if it exists, otherwise REVERT
    |   |
    |   +-- NO (empty calldata):
    |       |
    |       +-- Is ETH being sent? (msg.value > 0)
    |           |
    |           +-- YES -> Call receive() if it exists
    |           |          If no receive(), call fallback() if it exists
    |           |          If neither, REVERT
    |           |
    |           +-- NO -> Call receive() if it exists
    |                     If no receive(), call fallback() if it exists
    |                     If neither, REVERT
```

### The Two Special Functions

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract FallbackReceiveDemo {
    event Received(string method, address sender, uint256 value, bytes data);

    /// @notice Called when ETH is sent with empty calldata
    /// @dev Must be `external payable`. Cannot have arguments or return values.
    receive() external payable {
        emit Received("receive", msg.sender, msg.value, "");
    }

    /// @notice Called when no function matches, OR when calldata is empty
    ///         and receive() doesn't exist
    /// @dev Can optionally be `payable`. Can access msg.data.
    fallback() external payable {
        emit Received("fallback", msg.sender, msg.value, msg.data);
    }
}
```

### Why Proxies Need `fallback() external payable`

```solidity
contract ProxyExplanation {
    // A proxy defines NO user-facing functions (except maybe admin ones).
    // When a user calls transfer(), balanceOf(), etc., none of these
    // exist on the proxy. So EVERY call goes to fallback().
    
    // It must be payable because the implementation might have
    // payable functions (like deposit(), buy(), etc.)

    fallback() external payable {
        // Forward to implementation via delegatecall
    }

    // receive() is needed if the proxy should accept plain ETH transfers
    receive() external payable {}
}
```

**The Thinking Process:** Look at `Diamond.sol`. It defines only ONE regular function: `example()` (line 62). Everything else -- all facet functions -- hits the `fallback()`. The fallback looks up the selector in the Diamond's mapping and routes to the correct facet. The `receive()` on line 66 ensures the Diamond can accept plain ETH transfers.

---

## Part 2: Yul/Inline Assembly Basics

Yul is the low-level language you can embed in Solidity using `assembly { ... }` blocks. It gives you direct access to EVM opcodes.

### 2.1 Why Use Assembly in Proxies?

```solidity
// HIGH-LEVEL Solidity proxy fallback:
fallback() external payable {
    (bool success, bytes memory returnData) = implementation.delegatecall(msg.data);
    if (success) {
        assembly {
            return(add(returnData, 0x20), mload(returnData))
        }
    } else {
        assembly {
            revert(add(returnData, 0x20), mload(returnData))
        }
    }
}

// PURE ASSEMBLY proxy fallback (more gas efficient):
fallback() external payable {
    assembly {
        calldatacopy(0, 0, calldatasize())
        let result := delegatecall(gas(), impl, 0, calldatasize(), 0, 0)
        returndatacopy(0, 0, returndatasize())
        switch result
        case 0 { revert(0, returndatasize()) }
        default { return(0, returndatasize()) }
    }
}
```

The assembly version avoids:
- Memory allocation for `bytes memory returnData`
- ABI decoding overhead
- Extra memory copies
- Length prefix handling (`add(returnData, 0x20)`)

For a function that runs on EVERY single call to the proxy, saving even 200 gas matters.

### 2.2 The Essential Opcodes for Proxy Work

Here's every opcode you need to understand for proxy patterns:

#### Calldata Operations

```
calldatasize()              -> uint256: size of the calldata in bytes
calldatacopy(to, from, len) -> copies 'len' bytes of calldata starting at 'from'
                               into memory starting at position 'to'
calldataload(offset)        -> uint256: loads 32 bytes from calldata at 'offset'
```

#### Memory Operations

```
mload(offset)        -> uint256: loads 32 bytes from memory at 'offset'
mstore(offset, val)  -> stores 32-byte value 'val' at memory position 'offset'
mstore8(offset, val) -> stores 1 byte at memory position 'offset'
```

#### Storage Operations

```
sload(slot)       -> uint256: loads 32 bytes from storage slot 'slot'
sstore(slot, val) -> stores 32-byte value 'val' at storage slot 'slot'
```

#### Call Operations

```
delegatecall(gas, addr, inOffset, inLen, outOffset, outLen)
    -> uint256: 1 on success, 0 on revert
    
    gas:       gas to forward
    addr:      address to delegatecall
    inOffset:  memory position of input data
    inLen:     size of input data
    outOffset: memory position to write output (we usually use 0 and copy later)
    outLen:    expected output size (we use 0 because we don't know it ahead of time)
```

#### Return Data Operations

```
returndatasize()                 -> uint256: size of the data returned by last call
returndatacopy(to, from, len)    -> copies 'len' bytes of return data starting at
                                    'from' into memory at 'to'
```

#### Control Flow

```
return(offset, len)  -> halts execution and returns 'len' bytes from memory at 'offset'
revert(offset, len)  -> halts execution and reverts with 'len' bytes from memory at 'offset'
```

#### Utility

```
gas()                -> uint256: remaining gas
caller()             -> address: same as msg.sender
selfbalance()        -> uint256: balance of current contract
extcodesize(addr)    -> uint256: size of code at address (0 for EOAs)
```

---

## Part 3: Line-by-Line Annotation of Diamond.sol's Fallback

Let's annotate every line of the Diamond proxy's fallback:

```solidity
// contracts/Diamond.sol, lines 32-58

// 1. The fallback catches ALL calls that don't match defined functions.
//    It's payable so that payable facet functions work correctly.
fallback() external payable {

    // 2. Declare a storage pointer for the Diamond's central storage struct.
    //    This doesn't read storage yet -- it's just declaring a reference.
    LibDiamond.DiamondStorage storage ds;
    
    // 3. Get the storage position constant.
    //    This is keccak256("diamond.standard.diamond.storage") -- a fixed hash
    //    that determines WHERE in the 2^256 storage space the Diamond's data lives.
    bytes32 position = LibDiamond.DIAMOND_STORAGE_POSITION;
    
    // 4. ASSEMBLY: Point the storage reference to the correct slot.
    //    This is equivalent to "tell Solidity that our DiamondStorage struct
    //    starts at this specific storage position."
    assembly {
        ds.slot := position
        // After this line, ds.contractOwner reads from slot (position + offset_of_contractOwner)
        // ds.selectorToFacetAndPosition[x] reads from the correct derived slot
        // etc.
    }
    
    // 5. SELECTOR LOOKUP: Use msg.sig (first 4 bytes of calldata) to find
    //    which facet handles this function.
    //    This is a mapping read: bytes4 -> FacetAddressAndPosition -> address
    address facet = ds.selectorToFacetAndPosition[msg.sig].facetAddress;
    
    // 6. GUARD: If no facet is registered for this selector, revert.
    //    Without this check, we'd delegatecall to address(0), which would
    //    silently succeed (doing nothing) -- a dangerous behavior.
    require(facet != address(0), "Diamond: Function does not exist");
    
    // 7. ASSEMBLY: Forward the call to the facet via delegatecall.
    assembly {
        // 7a. Copy ALL calldata into memory starting at position 0.
        //     This includes the 4-byte selector AND all arguments.
        //     We're overwriting whatever was at memory[0..calldatasize].
        //     This is fine because we're about to return/revert anyway.
        calldatacopy(0, 0, calldatasize())
        
        // 7b. Execute delegatecall.
        //     - gas(): forward all remaining gas
        //     - facet: the target address we looked up
        //     - 0: input data starts at memory position 0
        //     - calldatasize(): input data is this many bytes
        //     - 0, 0: don't pre-allocate output buffer (we'll copy it ourselves)
        //     
        //     result = 1 if success, 0 if revert
        let result := delegatecall(gas(), facet, 0, calldatasize(), 0, 0)
        
        // 7c. Copy whatever the facet returned into memory at position 0.
        //     This overwrites the calldata we copied earlier (which we no longer need).
        //     returndatasize() tells us how many bytes the facet returned.
        returndatacopy(0, 0, returndatasize())
        
        // 7d. Forward the result to the original caller.
        switch result
        case 0 {
            // Facet reverted. Forward the revert reason to the caller.
            // The revert data is at memory[0..returndatasize].
            revert(0, returndatasize())
        }
        default {
            // Facet succeeded. Forward the return data to the caller.
            // The return data is at memory[0..returndatasize].
            return(0, returndatasize())
        }
    }
}
```

### Memory Layout During Execution

```
STEP 7a (calldatacopy):
Memory: [selector | arg1 | arg2 | ... | argN | ??? ]
        ^0                                     ^calldatasize

STEP 7b (delegatecall):
Facet code runs, using Diamond's storage.
Return data is in a special buffer (not in our memory yet).

STEP 7c (returndatacopy):
Memory: [return_data_byte_0 | ... | return_data_byte_N | ??? ]
        ^0                                              ^returndatasize

STEP 7d (return or revert):
Sends memory[0..returndatasize] back to the caller.
```

---

## Part 4: The Storage Slot Assignment Pattern

One of the most important assembly patterns in proxy contracts is the storage slot assignment:

```solidity
// From LibDiamond.sol, lines 52-61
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

### What Does `ds.slot := position` Actually Do?

In Solidity, when you declare `DiamondStorage storage ds`, the compiler needs to know WHERE in storage this struct starts. Normally, Solidity assigns sequential slots starting from 0. But with the assembly trick, you're telling the compiler:

"This struct doesn't start at slot 0. It starts at slot `position` (which is `keccak256("diamond.standard.diamond.storage")`)."

After this assignment:
- `ds.selectorToFacetAndPosition[selector]` reads from a slot derived from `position + mapping_offset + keccak256(selector, ...)`
- `ds.contractOwner` reads from `position + 4` (the 5th field in the struct)
- All derived slots are offset from `position` instead of from 0

### Why This Is Safe

The position is `keccak256("diamond.standard.diamond.storage")`:
```
= 0xc8fcad8db84d3cc18b4c41d551ea0ee66dd599cde068d998e57d5e09332c131b (example hash)
```

This is a 32-byte number in the range [0, 2^256). The probability of any normal Solidity variable being assigned to this slot (or any slot derived from it) is astronomically small. This is the same principle behind EIP-1967.

### Using This Pattern for Custom Storage

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library MyStorage {
    bytes32 constant STORAGE_POSITION = keccak256("my.custom.storage");

    struct AppState {
        uint256 counter;
        address admin;
        mapping(address => uint256) balances;
    }

    function getStorage() internal pure returns (AppState storage s) {
        bytes32 position = STORAGE_POSITION;
        assembly {
            s.slot := position
        }
    }
}

contract MyFacet {
    function increment() external {
        MyStorage.AppState storage s = MyStorage.getStorage();
        s.counter += 1;
    }

    function getCounter() external view returns (uint256) {
        return MyStorage.getStorage().counter;
    }
}
```

**The Thinking Process:** This pattern is the foundation of Diamond Storage. Each facet (or group of facets) can define its own storage library with its own namespace. Because each namespace is at a different keccak256 position, they can't collide with each other or with the Diamond's core storage. This solves the storage layout matching problem from Chapter 03 -- facets don't need to share a single sequential layout.

---

## Part 5: `extcodesize` -- Contract Existence Check

```solidity
// From LibDiamond.sol, lines 310-316
function enforceHasContractCode(address _contract) internal view {
    uint256 contractSize;
    assembly {
        contractSize := extcodesize(_contract)
    }
    if (contractSize <= 0) revert NoCode();
}
```

### What `extcodesize` Does

`extcodesize(address)` returns the number of bytes of code deployed at that address:
- **EOA (wallet):** Returns 0 (no code)
- **Contract:** Returns the size of the runtime bytecode
- **During constructor:** Returns 0 (code hasn't been stored yet!)

### Why It Matters for Proxies

As discussed in Chapter 03, `delegatecall` to an address with no code silently succeeds. This check ensures that when a facet is registered via `diamondCut`, it actually has code.

### The Constructor Caveat

```solidity
// DANGER: extcodesize returns 0 during construction
contract Gotcha {
    constructor() {
        // At this point, this contract's code hasn't been stored yet
        // extcodesize(address(this)) == 0 during construction!
        
        // This means you can't use extcodesize to check if an address
        // is a contract during that contract's constructor execution.
    }
}
```

This is a well-known edge case. For Diamond proxies, it's not a problem because facets are always deployed before being registered.

---

## Part 6: Complete Assembly Proxy -- Putting It All Together

Here's a complete proxy written with full assembly knowledge:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

/// @title Educational Assembly Proxy
/// @notice Demonstrates every assembly concept covered in this chapter
contract AssemblyProxy {
    // Storage slot for implementation address (EIP-1967 style)
    bytes32 private constant IMPL_SLOT =
        bytes32(uint256(keccak256("eip1967.proxy.implementation")) - 1);

    // Storage slot for admin address
    bytes32 private constant ADMIN_SLOT =
        bytes32(uint256(keccak256("eip1967.proxy.admin")) - 1);

    error NotAdmin();
    error NoContractCode();

    constructor(address _implementation, address _admin) {
        // Verify implementation has code
        uint256 codeSize;
        assembly {
            codeSize := extcodesize(_implementation)
        }
        if (codeSize == 0) revert NoContractCode();

        // Store implementation and admin in their respective slots
        assembly {
            sstore(IMPL_SLOT, _implementation)
            sstore(ADMIN_SLOT, _admin)
        }
    }

    /// @notice Upgrade to a new implementation (admin only)
    function upgradeTo(address newImplementation) external {
        // Check caller is admin
        address admin;
        assembly {
            admin := sload(ADMIN_SLOT)
        }
        if (msg.sender != admin) revert NotAdmin();

        // Verify new implementation has code
        uint256 codeSize;
        assembly {
            codeSize := extcodesize(newImplementation)
        }
        if (codeSize == 0) revert NoContractCode();

        // Store new implementation
        assembly {
            sstore(IMPL_SLOT, newImplementation)
        }
    }

    fallback() external payable {
        assembly {
            // Load implementation address from storage
            let impl := sload(IMPL_SLOT)

            // Copy calldata to memory
            calldatacopy(0, 0, calldatasize())

            // Delegatecall to implementation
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
```

---

## Part 7: The `return` and `revert` Opcodes -- Why They End Execution

An important subtlety: `return` and `revert` in assembly are NOT like Solidity's `return` statement. They are **EVM-level opcodes that immediately halt execution** and send data back to the caller.

```solidity
assembly {
    // This IMMEDIATELY stops the entire transaction frame.
    // No Solidity code after the assembly block will execute.
    // No event will be emitted. No state change after this will happen.
    return(0, returndatasize())
    
    // THIS CODE NEVER RUNS:
    // sstore(0, 1)
}
// THIS SOLIDITY CODE NEVER RUNS EITHER:
// emit SomeEvent();
```

This is why the Diamond's fallback can be written entirely in one assembly block -- after `return(0, returndatasize())` or `revert(0, returndatasize())`, execution is done. There's no need for a Solidity return statement.

---

## Common Mistakes / Pitfalls

1. **Forgetting that `return` in assembly halts everything.** Code after an assembly `return` never executes. This is different from Solidity's `return` keyword.

2. **Not making fallback `payable`.** If the fallback isn't payable, calls that send ETH will revert. Since the implementation might have payable functions, the proxy's fallback must be payable.

3. **Overwriting important memory.** The proxy fallback writes calldata to memory position 0 and then overwrites it with return data. This is safe ONLY because the function returns immediately after. In other contexts, writing to position 0 could corrupt data.

4. **Using `extcodesize` for reentrancy guards.** `extcodesize` returns 0 during construction, but the contract is still executing. Don't use it as a "is this a contract?" check in security-critical code.

5. **Forgetting the receive() function.** Without `receive()`, the proxy can't accept plain ETH transfers (like someone sending ETH from a wallet with no calldata).

6. **Mixing up `calldatasize` and `returndatasize`.** `calldatasize()` is the INPUT to the delegatecall. `returndatasize()` is the OUTPUT. Using the wrong one in `returndatacopy` will corrupt the return data.

---

## Key Takeaways

1. `fallback()` catches all calls that don't match a defined function. `receive()` handles plain ETH transfers. Together, they make proxy routing possible.

2. Production proxies use inline assembly (Yul) in the fallback for gas efficiency -- avoiding memory allocation and ABI encoding overhead.

3. The core proxy assembly pattern: `calldatacopy -> delegatecall -> returndatacopy -> return/revert`. Memorize this sequence.

4. `ds.slot := position` is how Diamond Storage works -- it tells Solidity to read/write a struct at an arbitrary storage position instead of slot 0.

5. `extcodesize` verifies that an address has deployed code. This prevents delegatecall to empty addresses (which silently succeeds).

6. `return` and `revert` in assembly are terminal -- they immediately halt execution and send data back to the caller.

---

## What's Next

With the foundations complete (storage, selectors, delegatecall, assembly), we're ready to study actual proxy patterns. In [Chapter 05](./05-proxy-pattern-eip1967.md), we'll implement a Transparent Proxy (EIP-1967) from scratch -- the most widely used proxy pattern and the one that introduces the concept of standardized storage slots.
