# 04 - Testing, Deployment, and Verification

> **Goal:** Run the tests, understand the results, deploy to testnet, and extend the Diamond

---

## Part 1: Running the Tests

### Prerequisites

Make sure you have Foundry and Node.js installed:

```bash
# Check Foundry
forge --version

# Check Node.js (needed for selector generation via FFI)
node --version

# Install Node dependencies
yarn install   # or npm install
```

### Running All Tests

```bash
# Run all tests with verbose output
forge test --match-contract ERC721DiamondTest -vvv

# Run a specific test
forge test --match-test testMint -vvv

# Run with gas reporting
forge test --match-contract ERC721DiamondTest --gas-report
```

### Expected Output

```
Ran 46 tests for test/ERC721Diamond.t.sol:ERC721DiamondTest
[PASS] testApprovalEvent()
[PASS] testApprovalForAllEvent()
[PASS] testApprove()
[PASS] testApproveByOperator()
[PASS] testApproveRevertsForUnauthorized()
[PASS] testBurn()
[PASS] testBurnRevertsForNonexistent()
[PASS] testEnumerableUpdatesOnTransfer()
[PASS] testLoupeShowsAllFacets()
[PASS] testLoupeShowsERC721Selectors()
[PASS] testMint()
[PASS] testMintAutoIncrements()
[PASS] testMintRevertsForNonOwner()
[PASS] testMintRevertsForZeroAddress()
[PASS] testMintWithSpecificId()
[PASS] testName()
... (46 total, all passing)
```

### Understanding Test Gas Costs

| Operation | Gas Used | Notes |
|-----------|----------|-------|
| mint() | ~171,000 | Includes storage writes + enumerable |
| transferFrom() | ~196,000 | Enumerable swap-and-pop adds cost |
| approve() | ~201,000 | Storage write for token approval |
| safeTransferFrom() to contract | ~348,000 | Transfer + callback to receiver |
| burn() | ~145,000 | Clears storage + enumerable |

---

## Part 2: Deployment to Local Network

### Using Foundry Script

Create `scripts/DeployERC721Diamond.s.sol`:

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "forge-std/Script.sol";
import "../contracts/Diamond.sol";
import "../contracts/interfaces/IDiamondCut.sol";
import "../contracts/facets/DiamondCutFacet.sol";
import "../contracts/facets/DiamondLoupeFacet.sol";
import "../contracts/facets/OwnershipFacet.sol";
import "../contracts/facets/ERC721Facet.sol";
import "../contracts/facets/ERC721MetadataFacet.sol";
import "../contracts/facets/ERC721EnumerableFacet.sol";
import "../contracts/facets/ERC721MintFacet.sol";
import "../contracts/upgradeInitializers/ERC721Init.sol";
import "../contracts/interfaces/IERC721.sol";
import "../contracts/interfaces/IERC721Metadata.sol";
import "../contracts/interfaces/IERC721Enumerable.sol";

contract DeployERC721Diamond is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        vm.startBroadcast(deployerPrivateKey);

        // 1. Deploy DiamondCutFacet
        DiamondCutFacet dCutFacet = new DiamondCutFacet();
        console.log("DiamondCutFacet:", address(dCutFacet));

        // 2. Deploy Diamond
        Diamond diamond = new Diamond(deployer, address(dCutFacet));
        console.log("Diamond:", address(diamond));

        // 3. Deploy all facets
        DiamondLoupeFacet dLoupe = new DiamondLoupeFacet();
        OwnershipFacet ownerF = new OwnershipFacet();
        ERC721Facet erc721Facet = new ERC721Facet();
        ERC721MetadataFacet metadataFacet = new ERC721MetadataFacet();
        ERC721EnumerableFacet enumerableFacet = new ERC721EnumerableFacet();
        ERC721MintFacet mintFacet = new ERC721MintFacet();
        ERC721Init erc721Init = new ERC721Init();

        // 4. Build FacetCut array
        IDiamondCut.FacetCut[] memory cuts = new IDiamondCut.FacetCut[](6);

        // DiamondLoupeFacet selectors
        bytes4[] memory loupeSelectors = new bytes4[](5);
        loupeSelectors[0] = DiamondLoupeFacet.facetAddress.selector;
        loupeSelectors[1] = DiamondLoupeFacet.facetAddresses.selector;
        loupeSelectors[2] = DiamondLoupeFacet.facetFunctionSelectors.selector;
        loupeSelectors[3] = DiamondLoupeFacet.facets.selector;
        loupeSelectors[4] = DiamondLoupeFacet.supportsInterface.selector;

        cuts[0] = IDiamondCut.FacetCut({
            facetAddress: address(dLoupe),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: loupeSelectors
        });

        // OwnershipFacet selectors
        bytes4[] memory ownerSelectors = new bytes4[](2);
        ownerSelectors[0] = OwnershipFacet.owner.selector;
        ownerSelectors[1] = OwnershipFacet.transferOwnership.selector;

        cuts[1] = IDiamondCut.FacetCut({
            facetAddress: address(ownerF),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: ownerSelectors
        });

        // ERC721Facet selectors
        bytes4[] memory erc721Selectors = new bytes4[](9);
        erc721Selectors[0] = IERC721.balanceOf.selector;
        erc721Selectors[1] = IERC721.ownerOf.selector;
        erc721Selectors[2] = bytes4(keccak256("safeTransferFrom(address,address,uint256,bytes)"));
        erc721Selectors[3] = bytes4(keccak256("safeTransferFrom(address,address,uint256)"));
        erc721Selectors[4] = IERC721.transferFrom.selector;
        erc721Selectors[5] = IERC721.approve.selector;
        erc721Selectors[6] = IERC721.setApprovalForAll.selector;
        erc721Selectors[7] = IERC721.getApproved.selector;
        erc721Selectors[8] = IERC721.isApprovedForAll.selector;

        cuts[2] = IDiamondCut.FacetCut({
            facetAddress: address(erc721Facet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: erc721Selectors
        });

        // ERC721MetadataFacet selectors
        bytes4[] memory metaSelectors = new bytes4[](4);
        metaSelectors[0] = IERC721Metadata.name.selector;
        metaSelectors[1] = IERC721Metadata.symbol.selector;
        metaSelectors[2] = IERC721Metadata.tokenURI.selector;
        metaSelectors[3] = ERC721MetadataFacet.setBaseURI.selector;

        cuts[3] = IDiamondCut.FacetCut({
            facetAddress: address(metadataFacet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: metaSelectors
        });

        // ERC721EnumerableFacet selectors
        bytes4[] memory enumSelectors = new bytes4[](3);
        enumSelectors[0] = IERC721Enumerable.totalSupply.selector;
        enumSelectors[1] = IERC721Enumerable.tokenByIndex.selector;
        enumSelectors[2] = IERC721Enumerable.tokenOfOwnerByIndex.selector;

        cuts[4] = IDiamondCut.FacetCut({
            facetAddress: address(enumerableFacet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: enumSelectors
        });

        // ERC721MintFacet selectors
        bytes4[] memory mintSelectors = new bytes4[](5);
        mintSelectors[0] = bytes4(keccak256("mint(address)"));
        mintSelectors[1] = bytes4(keccak256("safeMint(address)"));
        mintSelectors[2] = bytes4(keccak256("safeMint(address,bytes)"));
        mintSelectors[3] = ERC721MintFacet.mintWithId.selector;
        mintSelectors[4] = ERC721MintFacet.burn.selector;

        cuts[5] = IDiamondCut.FacetCut({
            facetAddress: address(mintFacet),
            action: IDiamondCut.FacetCutAction.Add,
            functionSelectors: mintSelectors
        });

        // 5. Execute diamondCut with initialization
        IDiamondCut(address(diamond)).diamondCut(
            cuts,
            address(erc721Init),
            abi.encodeCall(ERC721Init.init, ("DiamondNFT", "DNFT", 10000))
        );

        console.log("ERC721 Diamond deployed and initialized at:", address(diamond));

        vm.stopBroadcast();
    }
}
```

### Deploy to Local Anvil

```bash
# Terminal 1: Start local node
anvil

# Terminal 2: Deploy
forge script scripts/DeployERC721Diamond.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
```

---

## Part 3: Interacting with the Diamond

### Using Cast (Foundry CLI)

```bash
DIAMOND=0x... # Your Diamond address

# Read name
cast call $DIAMOND "name()" --rpc-url http://127.0.0.1:8545

# Read total supply
cast call $DIAMOND "totalSupply()" --rpc-url http://127.0.0.1:8545

# Mint a token (owner only)
cast send $DIAMOND "mint(address)" 0xYourAddress --private-key $PRIVATE_KEY --rpc-url http://127.0.0.1:8545

# Check owner of token 1
cast call $DIAMOND "ownerOf(uint256)" 1 --rpc-url http://127.0.0.1:8545

# Transfer
cast send $DIAMOND "transferFrom(address,address,uint256)" $FROM $TO 1 --private-key $PRIVATE_KEY --rpc-url http://127.0.0.1:8545

# Check facets via Loupe
cast call $DIAMOND "facetAddresses()" --rpc-url http://127.0.0.1:8545
```

---

## Part 4: Extending the Diamond -- Adding New Facets

The beauty of the Diamond pattern: you can add new functionality WITHOUT redeploying.

### Example: Adding ERC-2981 Royalties

```solidity
// 1. Create a new library for royalty storage
library LibRoyalty {
    bytes32 constant POSITION = keccak256("royalty.storage");
    struct RoyaltyStorage {
        address receiver;
        uint96 feeNumerator; // basis points (e.g., 500 = 5%)
    }
    function royaltyStorage() internal pure returns (RoyaltyStorage storage s) {
        bytes32 position = POSITION;
        assembly { s.slot := position }
    }
}

// 2. Create the facet
contract RoyaltyFacet {
    function royaltyInfo(uint256, uint256 salePrice)
        external view returns (address, uint256)
    {
        LibRoyalty.RoyaltyStorage storage s = LibRoyalty.royaltyStorage();
        uint256 royaltyAmount = (salePrice * s.feeNumerator) / 10000;
        return (s.receiver, royaltyAmount);
    }

    function setRoyalty(address receiver, uint96 feeNumerator) external {
        LibDiamond.enforceIsContractOwner();
        LibRoyalty.RoyaltyStorage storage s = LibRoyalty.royaltyStorage();
        s.receiver = receiver;
        s.feeNumerator = feeNumerator;
    }
}

// 3. Deploy and cut into the Diamond
RoyaltyFacet royaltyFacet = new RoyaltyFacet();
FacetCut[] memory cuts = new FacetCut[](1);
cuts[0] = FacetCut({
    facetAddress: address(royaltyFacet),
    action: FacetCutAction.Add,
    functionSelectors: [royaltyInfo.selector, setRoyalty.selector]
});
IDiamondCut(diamond).diamondCut(cuts, address(0), "");
```

### Example: Upgrading the Mint Facet

Change from free mint to paid mint WITHOUT redeploying the Diamond:

```solidity
// New MintFacetV2 with payment
contract ERC721MintFacetV2 {
    uint256 constant PRICE = 0.01 ether;

    function mint(address to) external payable returns (uint256 tokenId) {
        require(msg.value >= PRICE, "Insufficient payment");
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._mintWithAutoId(to);
    }

    // ... other functions unchanged
}

// Replace the old mint facet
FacetCut[] memory cuts = new FacetCut[](1);
cuts[0] = FacetCut({
    facetAddress: address(mintFacetV2),
    action: FacetCutAction.Replace,  // Replace, not Add!
    functionSelectors: [bytes4(keccak256("mint(address)"))]
});
IDiamondCut(diamond).diamondCut(cuts, address(0), "");
```

---

## Part 5: Common Issues and Debugging

### "Function does not exist"
The selector isn't registered. Check with the Loupe:
```bash
cast call $DIAMOND "facetAddress(bytes4)" 0xa9059cbb  # transfer selector
```

### "Diamond: Function does not exist" on safeTransferFrom
There are TWO `safeTransferFrom` overloads with different selectors:
```
safeTransferFrom(address,address,uint256)       -> 0x42842e0e
safeTransferFrom(address,address,uint256,bytes)  -> 0xb88d4fde
```
Both must be registered.

### Events not showing on Etherscan
Diamond events appear from the Diamond address, not the facet address. Etherscan needs the combined ABI (all facets) to decode them. Use the Loupe to reconstruct the full ABI.

### Storage corruption after upgrade
New facet's storage struct has different field order. Remember: **only append new fields**, never reorder.

---

## Part 6: Exercises

Now that you have a working ERC-721 Diamond, try these:

1. **Add a public mint function** that lets anyone mint (not just the owner), with a per-wallet limit of 5 tokens

2. **Add an allowlist facet** that maintains a merkle root, verifies proofs, and allows allowlisted addresses to mint before public mint

3. **Remove the Enumerable facet** and verify that core ERC-721 still works (transfers, approvals) but totalSupply/tokenByIndex revert

4. **Add ERC-2981 royalties** as a new facet (as shown above)

5. **Write an upgrade test** that deploys with MintFacetV1, mints some tokens, upgrades to MintFacetV2, and verifies that existing tokens are preserved

---

## Key Takeaways

1. The Diamond ERC-721 passes all 46 tests covering core functionality, metadata, enumerable, minting, burning, approvals, events, and Loupe verification.

2. Deployment follows the Diamond pattern: deploy DiamondCutFacet first, then Diamond, then all other facets, then `diamondCut` with initialization.

3. Extending the Diamond (royalties, paid minting, etc.) is a `diamondCut` call -- no redeployment needed.

4. Upgrading a facet uses `FacetCutAction.Replace` to swap implementations while preserving storage.

5. The Diamond looks like a standard ERC-721 to the outside world. Wallets, marketplaces, and dApps interact with it normally.
