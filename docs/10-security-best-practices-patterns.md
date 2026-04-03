# 10 - Security, Best Practices, and Advanced Patterns

> **Series:** Solidity Proxies & Diamond Contracts -- From Zero to Protocol Engineer
> **Prerequisite:** All previous chapters (01-09)
> **Goal:** Synthesize everything into security awareness, advanced patterns, and practical decision-making

---

## Why This Chapter Exists

You now understand the mechanics: delegatecall, storage slots, function selectors, fallback routing, and every proxy pattern from Transparent to Diamond. This chapter is about the things that go wrong, the patterns that prevent them, and the judgment calls that separate good protocol engineers from great ones.

---

## Part 1: Storage Collision Attacks and Prevention

### 1.1 The Classic Collision

The most common proxy vulnerability. Covered in Chapters 01 and 05, but worth a security-focused review:

```solidity
// Proxy storage:
// Slot 0: address implementation
// Slot 1: address admin

// Implementation storage:
// Slot 0: uint256 totalSupply   <-- COLLISION

// Attack: Call implementation.mint() through proxy
// mint() writes to slot 0 -> overwrites implementation address
// Proxy now delegates to a garbage address or attacker-controlled address
```

**Prevention:** EIP-1967 slots (`keccak256("name") - 1`) or Diamond Storage (`keccak256("namespace")`). Both place proxy metadata at pseudo-random positions in the 2^256 storage space.

### 1.2 Cross-Facet Storage Collision in Diamonds

Unique to Diamonds. If two facets use sequential storage layout:

```solidity
// FacetA (deployed independently)
contract FacetA {
    uint256 public valueA;  // Slot 0
}

// FacetB (deployed independently)
contract FacetB {
    uint256 public valueB;  // Also slot 0!
}
// Both delegatecall into the same Diamond -> slot 0 is shared -> corruption
```

**Prevention:** ALWAYS use Diamond Storage or AppStorage pattern. NEVER use sequential storage in facets.

### 1.3 Storage Layout Changes Between Upgrades

```solidity
// V1
contract TokenFacetV1 {
    // Diamond Storage
    struct TokenStorage {
        uint256 totalSupply;    // position + 0
        address owner;          // position + 1
    }
}

// V2 -- DANGEROUS: inserted variable before owner
contract TokenFacetV2 {
    struct TokenStorage {
        uint256 totalSupply;    // position + 0
        uint256 maxSupply;      // position + 1 -- SHIFTED owner!
        address owner;          // position + 2 -- was at position + 1!
    }
}
```

**Prevention:** Only APPEND new fields to storage structs. Never insert, reorder, or remove fields. If you need to deprecate a field, leave it in place and stop using it.

```solidity
// SAFE V2: Appended at the end
contract TokenFacetV2 {
    struct TokenStorage {
        uint256 totalSupply;    // position + 0 (unchanged)
        address owner;          // position + 1 (unchanged)
        uint256 maxSupply;      // position + 2 (NEW -- appended)
    }
}
```

---

## Part 2: Initialization Vulnerabilities

### 2.1 Unprotected Initializer

```solidity
// VULNERABLE: Anyone can call initialize at any time
contract VulnerableFacet {
    function initialize(address _owner) external {
        MyStorage.getState().owner = _owner;
    }
}

// Attack: Attacker calls initialize(attackerAddress) before the team does
// Or: Attacker calls initialize again after the team to reset the owner
```

**Prevention:** Use an initialization guard:

```solidity
contract SafeFacet {
    function initialize(address _owner) external {
        MyStorage.State storage s = MyStorage.getState();
        require(!s.initialized, "Already initialized");
        s.initialized = true;
        s.owner = _owner;
    }
}
```

### 2.2 Initializing the Implementation Instead of the Proxy

```solidity
// WRONG: This initializes the implementation's storage, not the proxy's
TokenFacet facet = new TokenFacet();
facet.initialize(ownerAddress);  // Writes to facet's OWN storage!

// RIGHT: Initialize through the Diamond (via delegatecall)
IDiamondCut(diamond).diamondCut(cuts, address(diamondInit), initCalldata);
// DiamondInit.init() runs via delegatecall -> writes to Diamond's storage
```

### 2.3 The Implementation Self-Destruct Attack (Historical)

Before Ethereum's Dencun upgrade removed the `SELFDESTRUCT` opcode's ability to destroy contracts, an attacker could potentially `selfdestruct` an uninitialized implementation contract. With `SELFDESTRUCT` deprecated, this attack vector is largely historical, but the principle remains: protect your implementation contracts from unauthorized access.

---

## Part 3: Selector Clashing

### 3.1 Accidental Clashes Between Facets

Two functions on different facets CAN have the same selector:

```solidity
// FacetA
function transfer(address to, uint256 amount) external;
// selector: 0xa9059cbb

// FacetB (hypothetical)
function collate_propagate_storage(bytes16) external;
// selector: 0xa9059cbb -- SAME selector!
```

The Diamond prevents this at the `diamondCut` level (`LibDiamond.addFunctions`, line 148):

```solidity
if (oldFacetAddress != address(0)) revert SelectorExists(selector);
```

### 3.2 Intentional Clashing (Attack Vector)

A malicious facet upgrade could register a selector that "shadows" an existing function:

```solidity
// Attacker proposes replacing 0xa9059cbb (transfer) with their malicious facet
// The malicious facet's transfer() sends all tokens to the attacker
```

**Prevention:** Multi-sig or timelock on `diamondCut`. The Diamond's `enforceIsContractOwner()` ensures only the owner can cut, but the owner account itself must be secured (multi-sig, timelock, governance).

### 3.3 Detecting Clashes Before Deployment

```solidity
// Before cutting, verify selectors don't exist
IDiamondLoupe loupe = IDiamondLoupe(diamond);
for (uint i = 0; i < newSelectors.length; i++) {
    address existing = loupe.facetAddress(newSelectors[i]);
    require(existing == address(0), "Selector already registered");
}
```

---

## Part 4: Access Control in delegatecall Context

### 4.1 msg.sender Preservation

Because `delegatecall` preserves `msg.sender`, access control in facets works correctly:

```solidity
// In OwnershipFacet (runs via delegatecall from Diamond):
function transferOwnership(address _newOwner) external override {
    LibDiamond.enforceIsContractOwner();
    // msg.sender is the ACTUAL caller (User), not the Diamond
    // enforceIsContractOwner checks: msg.sender == stored owner
    // This works correctly!
    LibDiamond.setContractOwner(_newOwner);
}
```

### 4.2 The address(this) Trap

```solidity
// In a facet (running via delegatecall):
function doSomething() external {
    address self = address(this);
    // self == Diamond's address, NOT the facet's address!
    
    // This means:
    // self.balance returns the Diamond's ETH balance
    // Sending ETH to self sends it to the Diamond
    // Any reference to "this contract" means the Diamond
}
```

### 4.3 Access Control Patterns for Diamonds

```solidity
// Pattern 1: Owner-only (simple, used in this repo)
library LibDiamond {
    function enforceIsContractOwner() internal view {
        if (msg.sender != diamondStorage().contractOwner) revert NotDiamondOwner();
    }
}

// Pattern 2: Role-based (more flexible)
library LibAccessControl {
    bytes32 constant STORAGE_POSITION = keccak256("access.control.storage");

    struct AccessStorage {
        mapping(bytes32 => mapping(address => bool)) roles;
    }

    function enforceRole(bytes32 role) internal view {
        AccessStorage storage s = getStorage();
        require(s.roles[role][msg.sender], "Missing role");
    }
}

// Pattern 3: Multi-sig (production-grade)
// The Diamond owner is a multi-sig wallet (e.g., Gnosis Safe)
// diamondCut requires N-of-M signatures to execute
```

---

## Part 5: The "Bricked Proxy" Problem

### 5.1 UUPS Bricking

Upgrading to an implementation without `upgradeTo()`. No recovery possible.

### 5.2 Diamond Bricking

Removing the `diamondCut` selector without a replacement. The Diamond can no longer be upgraded.

```solidity
// DANGEROUS: Removing diamondCut selector
FacetCut({
    facetAddress: address(0),
    action: FacetCutAction.Remove,
    functionSelectors: [IDiamondCut.diamondCut.selector]  // DON'T DO THIS
})
```

### 5.3 Prevention Strategies

1. **Make diamondCut immutable:** Define it directly on the Diamond contract (not as a facet). It becomes an immutable function that can't be removed.

2. **Timelock before executing cuts:** Give the community time to review and object.

3. **Multi-sig ownership:** Require multiple signers to execute cuts.

4. **Emergency recovery:** Include an immutable function on the Diamond that can restore the DiamondCutFacet in case of accidental removal.

---

## Part 6: Upgrade Safety Checklist

Before executing any proxy upgrade or Diamond cut:

- [ ] **Storage layout compatibility:** New variables only APPENDED, never inserted or removed
- [ ] **Selector verification:** No conflicts with existing selectors
- [ ] **Init function tested:** If using an init function, verify it works correctly in a forked test
- [ ] **Facet has code:** Implementation/facet address has bytecode (`extcodesize > 0`)
- [ ] **Access control preserved:** Owner/admin settings survive the upgrade
- [ ] **Critical functions survive:** `diamondCut` (Diamond) or `upgradeTo` (UUPS) still work after the upgrade
- [ ] **ERC-165 updated:** New interfaces registered, removed interfaces unregistered
- [ ] **Loupe verification:** Post-upgrade, query the Loupe to confirm correct state
- [ ] **Tests pass:** Run the full test suite against the upgraded state
- [ ] **Audit trail:** Emit events for all changes (DiamondCut event, Upgraded event)

---

## Part 7: Advanced Diamond Patterns

### 7.1 The AppStorage Pattern

Instead of each facet having its own storage namespace, ALL facets share a single storage struct:

```solidity
// AppStorage -- shared by ALL facets
struct AppStorage {
    // Token data
    string name;
    string symbol;
    uint256 totalSupply;
    mapping(address => uint256) balances;
    mapping(address => mapping(address => uint256)) allowances;

    // Staking data
    mapping(address => uint256) stakes;
    uint256 totalStaked;

    // Governance data
    mapping(uint256 => Proposal) proposals;
    uint256 proposalCount;

    // Access control
    address owner;
    bool paused;
}

library LibAppStorage {
    bytes32 constant POSITION = keccak256("app.storage");

    function appStorage() internal pure returns (AppStorage storage s) {
        bytes32 position = POSITION;
        assembly {
            s.slot := position
        }
    }
}

// Facets access the shared storage
contract TokenFacet {
    function transfer(address to, uint256 amount) external {
        AppStorage storage s = LibAppStorage.appStorage();
        s.balances[msg.sender] -= amount;
        s.balances[to] += amount;
    }
}

contract StakingFacet {
    function stake(uint256 amount) external {
        AppStorage storage s = LibAppStorage.appStorage();
        s.balances[msg.sender] -= amount;  // Access token data from staking facet!
        s.stakes[msg.sender] += amount;
        s.totalStaked += amount;
    }
}
```

**AppStorage vs Diamond Storage:**

| Aspect | Diamond Storage | AppStorage |
|--------|----------------|------------|
| Isolation | Each facet has its own namespace | All facets share one struct |
| Cross-facet access | Requires importing other facet's storage library | Direct -- it's the same struct |
| Collision risk | Very low (separate namespaces) | Medium (must coordinate struct changes) |
| Simplicity | More boilerplate | Less boilerplate |
| Best for | Large teams, modular systems | Small teams, tightly coupled facets |

### 7.2 Multi-Namespace Diamond Storage

Hybrid approach: group related facets into shared namespaces:

```solidity
// Namespace 1: Token-related facets
library TokenStorage {
    bytes32 constant POSITION = keccak256("token.storage");
    struct State { uint256 totalSupply; mapping(address => uint256) balances; }
}

// Namespace 2: Governance-related facets
library GovStorage {
    bytes32 constant POSITION = keccak256("governance.storage");
    struct State { mapping(uint256 => Proposal) proposals; uint256 proposalCount; }
}

// TokenFacet uses TokenStorage
// GovernanceFacet uses GovStorage
// A bridge facet might use both (read-only from the other namespace)
```

### 7.3 Shared Internal Functions Pattern

Facets can share logic through internal library functions:

```solidity
library LibToken {
    function _transfer(
        AppStorage storage s,
        address from,
        address to,
        uint256 amount
    ) internal {
        require(s.balances[from] >= amount, "Insufficient balance");
        s.balances[from] -= amount;
        s.balances[to] += amount;
    }
}

// Both facets reuse the same transfer logic
contract TokenFacet {
    function transfer(address to, uint256 amount) external {
        AppStorage storage s = LibAppStorage.appStorage();
        LibToken._transfer(s, msg.sender, to, amount);
    }
}

contract StakingFacet {
    function unstake(uint256 amount) external {
        AppStorage storage s = LibAppStorage.appStorage();
        s.stakes[msg.sender] -= amount;
        s.totalStaked -= amount;
        LibToken._transfer(s, address(this), msg.sender, amount);
    }
}
```

---

## Part 8: Gas Considerations

### 8.1 Proxy Overhead Per Call

| Component | Gas Cost | Notes |
|-----------|----------|-------|
| SLOAD (read impl address) | ~2100 | Warm = 100, Cold = 2100 |
| calldatacopy | ~3 per word | Usually small |
| delegatecall base | ~100 | Fixed cost |
| delegatecall input | ~3 per word | Calldata forwarding |
| returndatacopy | ~3 per word | Return data forwarding |
| **Total overhead** | **~2600-4200** | Depends on pattern and data size |

### 8.2 Diamond-Specific Costs

The Diamond's fallback does a mapping lookup (`selectorToFacetAndPosition[msg.sig]`), which costs:
- Cold SLOAD: ~2100 gas (first access in a transaction)
- Warm SLOAD: ~100 gas (subsequent accesses)

For transactions that make multiple calls to the same Diamond, subsequent calls are much cheaper.

### 8.3 Custom Errors Save Gas

This repository uses custom errors throughout (`LibDiamond.sol`):

```solidity
// Custom error: ~120 gas for revert
if (condition) revert SelectorExists(selector);

// require with string: ~320 gas for revert (string stored in bytecode)
require(!condition, "LibDiamond: selector already exists");
```

Savings: ~200 gas per revert. Adds up across all error paths.

---

## Part 9: Testing Strategies

### 9.1 Unit Testing Facets in Isolation

```solidity
// Test the facet logic without the Diamond
contract TokenFacetTest is Test {
    TokenFacet facet;

    function setUp() public {
        facet = new TokenFacet();
        // Initialize storage directly for testing
    }

    function testTransfer() public {
        // Test facet logic in isolation
    }
}
```

**Caveat:** Isolated tests use the facet's own storage, not a Diamond's. Storage behavior may differ.

### 9.2 Integration Testing Through the Diamond

```solidity
// Test through the Diamond (recommended for most tests)
contract DiamondIntegrationTest is Test {
    Diamond diamond;

    function setUp() public {
        // Deploy Diamond with all facets (like the deployment script)
        // This tests the full delegatecall chain
    }

    function testTransferThroughDiamond() public {
        TokenFacet(address(diamond)).transfer(bob, 100);
        // This goes through: fallback -> lookup -> delegatecall -> facet
        // Tests the real execution path
    }
}
```

### 9.3 Upgrade Testing

```solidity
function testUpgradePreservesState() public {
    // 1. Set up initial state
    TokenFacet(address(diamond)).mint(alice, 1000);

    // 2. Deploy new facet
    TokenFacetV2 newFacet = new TokenFacetV2();

    // 3. Execute diamond cut
    FacetCut[] memory cuts = new FacetCut[](1);
    cuts[0] = FacetCut({
        facetAddress: address(newFacet),
        action: FacetCutAction.Replace,
        functionSelectors: selectors
    });
    IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");

    // 4. Verify state is preserved
    assertEq(TokenFacetV2(address(diamond)).balanceOf(alice), 1000);

    // 5. Verify new functionality works
    TokenFacetV2(address(diamond)).newFunction();
}
```

### 9.4 Invariant Testing

```solidity
// Fuzz test that the Diamond's internal state stays consistent
function invariant_selectorsMatchFacets() public {
    address[] memory addrs = IDiamondLoupe(address(diamond)).facetAddresses();
    for (uint i = 0; i < addrs.length; i++) {
        bytes4[] memory sels = IDiamondLoupe(address(diamond))
            .facetFunctionSelectors(addrs[i]);
        for (uint j = 0; j < sels.length; j++) {
            // Every selector should point back to this facet
            assertEq(
                IDiamondLoupe(address(diamond)).facetAddress(sels[j]),
                addrs[i]
            );
        }
    }
}
```

---

## Part 10: Decision Matrix -- When to Use Which Proxy

### Choose NO proxy when:
- Contract logic is simple and unlikely to change
- Immutability is a feature (trust guarantees)
- Gas optimization is critical (no proxy overhead)

### Choose Transparent Proxy (EIP-1967) when:
- Standard upgrade needs with clear admin role
- Using OpenZeppelin's battle-tested implementation
- Admin/user separation is important
- You want the simplest upgrade path

### Choose UUPS (EIP-1822) when:
- Gas efficiency matters (no admin check per call)
- You want a minimal proxy contract
- Your team can guarantee upgrade functions in every version
- Single implementation is sufficient

### Choose Minimal Proxy / Clone (EIP-1167) when:
- Deploying many identical contract instances
- Upgrades are NOT needed (each instance is permanent)
- Gas-efficient factory pattern
- Each instance needs its own storage but shared logic

### Choose Diamond (EIP-2535) when:
- Contract exceeds 24KB bytecode limit
- Need surgical upgrades (change individual functions)
- Building modular architecture with distinct concerns
- Want on-chain introspection (Loupe)
- Need atomic multi-facet upgrades
- Protocol will evolve significantly over time

### Quick Reference

```
Simple token:              UUPS or Transparent
Large DeFi protocol:       Diamond
NFT collection factory:    Minimal Proxy / Clone
DAO with many modules:     Diamond
Upgradeable vault:         UUPS
Permanent escrow:          No proxy (or Clone)
Protocol > 24KB:           Diamond (no other option)
```

---

## Part 11: Resources for Further Learning

### EIPs and Standards
- EIP-2535 (Diamond Standard): https://eips.ethereum.org/EIPS/eip-2535
- EIP-1967 (Proxy Storage Slots): https://eips.ethereum.org/EIPS/eip-1967
- EIP-1822 (UUPS): https://eips.ethereum.org/EIPS/eip-1822
- EIP-1167 (Minimal Proxy): https://eips.ethereum.org/EIPS/eip-1167
- EIP-170 (Contract Code Size Limit): https://eips.ethereum.org/EIPS/eip-170

### Beginner Track
- Rareskills -- Basics of Solidity: https://rareskills.io/learn-solidity
- Cyfrin -- Blockchain Basics: https://updraft.cyfrin.io/courses/blockchain-basics
- Cyfrin -- Smart Contract Development: https://updraft.cyfrin.io/courses/solidity
- Rareskills -- Solidity Style Guide: https://rareskills.io/post/solidity-style-guide
- Rareskills -- Solidity Beginner Mistakes: https://rareskills.io/post/solidity-beginner-mistakes
- Cyfrin -- Foundry Fundamentals: https://updraft.cyfrin.io/courses/foundry
- Rareskills -- Foundry Testing: https://rareskills.io/post/foundry-testing-solidity
- Rareskills -- Solidity Events: https://rareskills.io/post/ethereum-events
- Rareskills -- ERC 4626: https://rareskills.io/post/erc4626

### Intermediate Track
- Cyfrin -- Advanced Foundry: https://updraft.cyfrin.io/courses/advanced-foundry
- Rareskills -- Invariant Testing: https://rareskills.io/post/invariant-testing-solidity
- ConsenSys -- Solidity Best Practices: https://consensysdiligence.github.io/smart-contract-best-practices/development-recommendations/
- Rareskills -- Function Selectors: https://rareskills.io/post/function-selector
- Rareskills -- EOAs, CREATE & CREATE2: https://rareskills.io/post/ethereum-address-derivation
- Rareskills -- Solidity Staticcall: https://rareskills.io/post/solidity-staticcall
- Rareskills -- Low Level Call: https://rareskills.io/post/low-level-call-solidity

### Advanced Track
- Rareskills -- Proxy Patterns: https://rareskills.io/proxy-patterns
- Cyfrin -- Smart Contract Security: https://updraft.cyfrin.io/courses/security
- Rareskills -- Gas Optimization: https://rareskills.io/post/gas-optimization
- Rareskills -- Smart Contract Security: https://rareskills.io/post/smart-contract-security
- Rareskills -- Diamond Proxy: https://rareskills.io/post/diamond-proxy
- Github -- Awesome Diamonds: https://github.com/mudgen/awesome-diamonds

### Diamond-Specific Resources
- Nick Mudge's articles on EIP-2535 (the author of the standard)
- EIP-2535 Diamonds Discord server
- This repository: Foundry-Hardhat-Diamonds (the codebase you've been studying)

---

## Final Takeaways -- The Protocol Engineer's Perspective

1. **Every proxy is a trade-off.** More upgradability means more attack surface. Choose the minimum proxy complexity that meets your requirements.

2. **Storage is sacred.** The number one category of proxy bugs is storage collisions. Use EIP-1967 slots for single-implementation proxies and Diamond Storage for multi-facet systems. Never use sequential storage layout in proxy-related code.

3. **Test upgrades, not just functions.** The most dangerous moment in a proxy's life is during an upgrade. Test the upgrade path as rigorously as the business logic.

4. **Immutability is a feature, not a limitation.** Some functions (like `diamondCut` or critical safety mechanisms) should be immutable. Not everything needs to be upgradeable.

5. **The Diamond pattern is not always the answer.** If your contract fits in 24KB and needs simple upgrades, UUPS is simpler and cheaper. Use Diamonds when you genuinely need modular, multi-facet architecture.

6. **Think in storage slots, not variable names.** At the EVM level, there are no variable names. Understanding the mapping between your Solidity code and the underlying storage slots is what separates proxy engineers from proxy victims.

7. **Security is a process, not a feature.** Multi-sig ownership, timelocks, upgrade freezes, Loupe verification, and comprehensive testing are all part of the security posture. No single mechanism is sufficient.

---

## Congratulations

You've completed the entire series. You now understand:
- How the EVM stores data and routes calls
- How `delegatecall` enables code reuse across storage contexts
- How fallback functions and assembly create efficient proxy routing
- All four major proxy patterns (Transparent, UUPS, Minimal, Diamond) and when to use each
- The Diamond Standard in detail -- every line of a production implementation
- Security considerations, advanced patterns, and the thinking process behind architectural decisions

You're ready to read, audit, and build Diamond proxy systems. Welcome to protocol engineering.
