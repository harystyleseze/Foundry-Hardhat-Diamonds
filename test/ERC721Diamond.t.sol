// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "forge-std/Test.sol";

// Diamond core
import "../contracts/Diamond.sol";
import "../contracts/interfaces/IDiamondCut.sol";
import "../contracts/interfaces/IDiamondLoupe.sol";
import "../contracts/interfaces/IERC165.sol";
import "../contracts/interfaces/IERC173.sol";
import "../contracts/facets/DiamondCutFacet.sol";
import "../contracts/facets/DiamondLoupeFacet.sol";
import "../contracts/facets/OwnershipFacet.sol";

// ERC-721
import "../contracts/interfaces/IERC721.sol";
import "../contracts/interfaces/IERC721Metadata.sol";
import "../contracts/interfaces/IERC721Enumerable.sol";
import "../contracts/interfaces/IERC721Receiver.sol";
import "../contracts/facets/ERC721Facet.sol";
import "../contracts/facets/ERC721MetadataFacet.sol";
import "../contracts/facets/ERC721EnumerableFacet.sol";
import "../contracts/facets/ERC721MintFacet.sol";
import "../contracts/facets/ERC721MintFacetV2.sol";
import "../contracts/upgradeInitializers/ERC721Init.sol";

// ============ Mock Contracts ============

contract ERC721ReceiverMock is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata)
        external pure override returns (bytes4)
    {
        return IERC721Receiver.onERC721Received.selector;
    }
}

contract ERC721ReceiverRejecter is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata)
        external pure override returns (bytes4)
    {
        return 0xdeadbeef;
    }
}

contract NonReceiver {}

// ============ Main Test Contract ============

contract ERC721DiamondTest is Test, IDiamondCut {
    Diamond diamond;
    DiamondCutFacet dCutFacet;
    DiamondLoupeFacet dLoupe;
    OwnershipFacet ownerF;
    ERC721Facet erc721Facet;
    ERC721MetadataFacet metadataFacet;
    ERC721EnumerableFacet enumerableFacet;
    ERC721MintFacet mintFacet;
    ERC721Init erc721Init;

    address owner = address(this);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address charlie = address(0xC4A411E);

    // ============ Deploy Helper ============

    function setUp() public {
        // 1. Deploy core Diamond
        dCutFacet = new DiamondCutFacet();
        diamond = new Diamond(owner, address(dCutFacet));

        // 2. Deploy all facets
        dLoupe = new DiamondLoupeFacet();
        ownerF = new OwnershipFacet();
        erc721Facet = new ERC721Facet();
        metadataFacet = new ERC721MetadataFacet();
        enumerableFacet = new ERC721EnumerableFacet();
        mintFacet = new ERC721MintFacet();
        erc721Init = new ERC721Init();

        // 3. Build cut array
        FacetCut[] memory cuts = new FacetCut[](6);

        cuts[0] = FacetCut({
            facetAddress: address(dLoupe),
            action: FacetCutAction.Add,
            functionSelectors: generateSelectors("DiamondLoupeFacet")
        });

        cuts[1] = FacetCut({
            facetAddress: address(ownerF),
            action: FacetCutAction.Add,
            functionSelectors: generateSelectors("OwnershipFacet")
        });

        cuts[2] = FacetCut({
            facetAddress: address(erc721Facet),
            action: FacetCutAction.Add,
            functionSelectors: getERC721FacetSelectors()
        });

        cuts[3] = FacetCut({
            facetAddress: address(metadataFacet),
            action: FacetCutAction.Add,
            functionSelectors: getERC721MetadataFacetSelectors()
        });

        cuts[4] = FacetCut({
            facetAddress: address(enumerableFacet),
            action: FacetCutAction.Add,
            functionSelectors: getERC721EnumerableFacetSelectors()
        });

        cuts[5] = FacetCut({
            facetAddress: address(mintFacet),
            action: FacetCutAction.Add,
            functionSelectors: getERC721MintFacetV1Selectors()
        });

        // 4. Execute diamondCut with init
        IDiamondCut(address(diamond)).diamondCut(
            cuts,
            address(erc721Init),
            abi.encodeCall(ERC721Init.init, ("DiamondNFT", "DNFT", 10000))
        );
    }

    function generateSelectors(string memory _facetName)
        internal returns (bytes4[] memory selectors)
    {
        string[] memory cmd = new string[](3);
        cmd[0] = "node";
        cmd[1] = "scripts/genSelectors.js";
        cmd[2] = _facetName;
        bytes memory res = vm.ffi(cmd);
        selectors = abi.decode(res, (bytes4[]));
    }

    function diamondCut(FacetCut[] calldata, address, bytes calldata) external override {}

    // ============================================================
    //                    DEPLOYMENT TESTS
    // ============================================================

    function testDeployDiamondHasCorrectOwner() public {
        assertEq(OwnershipFacet(address(diamond)).owner(), owner);
    }

    function testDeployRegistersAllFacets() public {
        address[] memory facets = IDiamondLoupe(address(diamond)).facetAddresses();
        assertEq(facets.length, 7); // Cut + Loupe + Owner + ERC721 + Meta + Enum + Mint
    }

    function testDeployRegistersERC165Interfaces() public {
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC165).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721Metadata).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721Enumerable).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IDiamondCut).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IDiamondLoupe).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC173).interfaceId));
    }

    function testDeployInitializesMetadata() public {
        assertEq(IERC721Metadata(address(diamond)).name(), "DiamondNFT");
        assertEq(IERC721Metadata(address(diamond)).symbol(), "DNFT");
    }

    function testDeployStartsWithZeroSupply() public {
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 0);
    }

    // ============================================================
    //                    MINT TESTS
    // ============================================================

    function testMint() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), alice);
    }

    function testMintAutoIncrements() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).mint(bob);
        ERC721MintFacet(address(diamond)).mint(alice);

        assertEq(IERC721(address(diamond)).ownerOf(1), alice);
        assertEq(IERC721(address(diamond)).ownerOf(2), bob);
        assertEq(IERC721(address(diamond)).ownerOf(3), alice);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 2);
    }

    function testMintWithSpecificId() public {
        ERC721MintFacet(address(diamond)).mintWithId(alice, 42);
        assertEq(IERC721(address(diamond)).ownerOf(42), alice);
    }

    function testMintRevertsForNonOwner() public {
        vm.prank(alice);
        vm.expectRevert();
        ERC721MintFacet(address(diamond)).mint(alice);
    }

    function testMintRevertsForZeroAddress() public {
        vm.expectRevert();
        ERC721MintFacet(address(diamond)).mint(address(0));
    }

    function testSafeMintToEOA() public {
        ERC721MintFacet(address(diamond)).safeMint(alice);
        assertEq(IERC721(address(diamond)).ownerOf(1), alice);
    }

    function testSafeMintToReceiver() public {
        ERC721ReceiverMock receiver = new ERC721ReceiverMock();
        ERC721MintFacet(address(diamond)).safeMint(address(receiver));
        assertEq(IERC721(address(diamond)).ownerOf(1), address(receiver));
    }

    function testSafeMintRevertsForNonReceiver() public {
        NonReceiver nr = new NonReceiver();
        vm.expectRevert();
        ERC721MintFacet(address(diamond)).safeMint(address(nr));
    }

    function testSafeMintRevertsForRejecter() public {
        ERC721ReceiverRejecter rej = new ERC721ReceiverRejecter();
        vm.expectRevert();
        ERC721MintFacet(address(diamond)).safeMint(address(rej));
    }

    // ============================================================
    //                    TRANSFER TESTS
    // ============================================================

    function testTransferFrom() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).transferFrom(alice, bob, 1);

        assertEq(IERC721(address(diamond)).ownerOf(1), bob);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 0);
        assertEq(IERC721(address(diamond)).balanceOf(bob), 1);
    }

    function testTransferFromByApproved() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).approve(bob, 1);
        vm.prank(bob);
        IERC721(address(diamond)).transferFrom(alice, charlie, 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), charlie);
    }

    function testTransferFromByOperator() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).setApprovalForAll(bob, true);
        vm.prank(bob);
        IERC721(address(diamond)).transferFrom(alice, charlie, 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), charlie);
    }

    function testTransferClearsApproval() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).approve(bob, 1);
        assertEq(IERC721(address(diamond)).getApproved(1), bob);

        vm.prank(alice);
        IERC721(address(diamond)).transferFrom(alice, charlie, 1);
        assertEq(IERC721(address(diamond)).getApproved(1), address(0));
    }

    function testTransferRevertsForUnauthorized() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(bob);
        vm.expectRevert();
        IERC721(address(diamond)).transferFrom(alice, bob, 1);
    }

    function testTransferRevertsForWrongFrom() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        vm.expectRevert();
        IERC721(address(diamond)).transferFrom(bob, charlie, 1);
    }

    function testTransferRevertsToZeroAddress() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        vm.expectRevert();
        IERC721(address(diamond)).transferFrom(alice, address(0), 1);
    }

    function testSafeTransferToEOA() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).safeTransferFrom(alice, bob, 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), bob);
    }

    function testSafeTransferToReceiverContract() public {
        ERC721ReceiverMock receiver = new ERC721ReceiverMock();
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).safeTransferFrom(alice, address(receiver), 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), address(receiver));
    }

    function testSafeTransferRevertsForNonReceiver() public {
        NonReceiver nr = new NonReceiver();
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        vm.expectRevert();
        IERC721(address(diamond)).safeTransferFrom(alice, address(nr), 1);
    }

    // ============================================================
    //                    APPROVAL TESTS
    // ============================================================

    function testApprove() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).approve(bob, 1);
        assertEq(IERC721(address(diamond)).getApproved(1), bob);
    }

    function testApproveByOperator() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(alice);
        IERC721(address(diamond)).setApprovalForAll(bob, true);
        vm.prank(bob);
        IERC721(address(diamond)).approve(charlie, 1);
        assertEq(IERC721(address(diamond)).getApproved(1), charlie);
    }

    function testApproveRevertsForUnauthorized() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.prank(bob);
        vm.expectRevert();
        IERC721(address(diamond)).approve(charlie, 1);
    }

    function testSetApprovalForAll() public {
        vm.prank(alice);
        IERC721(address(diamond)).setApprovalForAll(bob, true);
        assertTrue(IERC721(address(diamond)).isApprovedForAll(alice, bob));
        vm.prank(alice);
        IERC721(address(diamond)).setApprovalForAll(bob, false);
        assertFalse(IERC721(address(diamond)).isApprovedForAll(alice, bob));
    }

    function testSetApprovalForAllRevertsForZeroOperator() public {
        vm.prank(alice);
        vm.expectRevert();
        IERC721(address(diamond)).setApprovalForAll(address(0), true);
    }

    // ============================================================
    //                    ENUMERABLE TESTS
    // ============================================================

    function testTotalSupply() public {
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 0);
        ERC721MintFacet(address(diamond)).mint(alice);
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 1);
        ERC721MintFacet(address(diamond)).mint(bob);
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 2);
    }

    function testTokenByIndex() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).mint(bob);
        ERC721MintFacet(address(diamond)).mint(charlie);
        assertEq(IERC721Enumerable(address(diamond)).tokenByIndex(0), 1);
        assertEq(IERC721Enumerable(address(diamond)).tokenByIndex(1), 2);
        assertEq(IERC721Enumerable(address(diamond)).tokenByIndex(2), 3);
    }

    function testTokenByIndexRevertsOutOfBounds() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.expectRevert();
        IERC721Enumerable(address(diamond)).tokenByIndex(1);
    }

    function testTokenOfOwnerByIndex() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).mint(bob);
        ERC721MintFacet(address(diamond)).mint(alice);
        assertEq(IERC721Enumerable(address(diamond)).tokenOfOwnerByIndex(alice, 0), 1);
        assertEq(IERC721Enumerable(address(diamond)).tokenOfOwnerByIndex(alice, 1), 3);
        assertEq(IERC721Enumerable(address(diamond)).tokenOfOwnerByIndex(bob, 0), 2);
    }

    function testEnumerableUpdatesOnTransfer() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).mint(alice);

        vm.prank(alice);
        IERC721(address(diamond)).transferFrom(alice, bob, 1);

        assertEq(IERC721(address(diamond)).balanceOf(alice), 1);
        assertEq(IERC721Enumerable(address(diamond)).tokenOfOwnerByIndex(alice, 0), 2);
        assertEq(IERC721Enumerable(address(diamond)).tokenOfOwnerByIndex(bob, 0), 1);
    }

    // ============================================================
    //                    BURN TESTS
    // ============================================================

    function testBurn() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).burn(1);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 0);
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 0);
    }

    function testBurnRevertsForNonexistent() public {
        vm.expectRevert();
        ERC721MintFacet(address(diamond)).burn(999);
    }

    function testOwnerOfRevertsAfterBurn() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        ERC721MintFacet(address(diamond)).burn(1);
        vm.expectRevert();
        IERC721(address(diamond)).ownerOf(1);
    }

    // ============================================================
    //                    METADATA TESTS
    // ============================================================

    function testTokenURIWithBaseURI() public {
        ERC721MetadataFacet(address(diamond)).setBaseURI("https://api.example.com/nft/");
        ERC721MintFacet(address(diamond)).mint(alice);
        assertEq(IERC721Metadata(address(diamond)).tokenURI(1), "https://api.example.com/nft/1");
    }

    function testTokenURIRevertsForNonexistentToken() public {
        vm.expectRevert();
        IERC721Metadata(address(diamond)).tokenURI(999);
    }

    // ============================================================
    //                    EVENT TESTS
    // ============================================================

    function testTransferEventOnMint() public {
        vm.expectEmit(true, true, true, true);
        emit IERC721.Transfer(address(0), alice, 1);
        ERC721MintFacet(address(diamond)).mint(alice);
    }

    function testTransferEventOnTransfer() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.expectEmit(true, true, true, true);
        emit IERC721.Transfer(alice, bob, 1);
        vm.prank(alice);
        IERC721(address(diamond)).transferFrom(alice, bob, 1);
    }

    function testApprovalEvent() public {
        ERC721MintFacet(address(diamond)).mint(alice);
        vm.expectEmit(true, true, true, true);
        emit IERC721.Approval(alice, bob, 1);
        vm.prank(alice);
        IERC721(address(diamond)).approve(bob, 1);
    }

    function testApprovalForAllEvent() public {
        vm.expectEmit(true, true, true, true);
        emit IERC721.ApprovalForAll(alice, bob, true);
        vm.prank(alice);
        IERC721(address(diamond)).setApprovalForAll(bob, true);
    }

    // ============================================================
    //           UPGRADE TESTS: Replace MintFacet V1 -> V2
    // ============================================================

    function testUpgradeMintFacetPreservesState() public {
        // --- Phase 1: Mint with V1 ---
        ERC721MintFacet(address(diamond)).mint(alice); // token 1
        ERC721MintFacet(address(diamond)).mint(alice); // token 2
        ERC721MintFacet(address(diamond)).mint(bob);   // token 3

        assertEq(IERC721(address(diamond)).balanceOf(alice), 2);
        assertEq(IERC721(address(diamond)).balanceOf(bob), 1);
        assertEq(IERC721(address(diamond)).ownerOf(1), alice);
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 3);

        // --- Phase 2: Upgrade MintFacet V1 -> V2 ---
        ERC721MintFacetV2 mintFacetV2 = new ERC721MintFacetV2();

        // Replace existing selectors + add the new mintVersion() selector
        FacetCut[] memory cuts = new FacetCut[](2);

        // Replace V1 selectors with V2
        cuts[0] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Replace,
            functionSelectors: getERC721MintFacetV1Selectors()
        });

        // Add the new mintVersion() function
        bytes4[] memory newSelectors = new bytes4[](1);
        newSelectors[0] = ERC721MintFacetV2.mintVersion.selector;
        cuts[1] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Add,
            functionSelectors: newSelectors
        });

        IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");

        // --- Phase 3: Verify state preserved after upgrade ---
        assertEq(IERC721(address(diamond)).balanceOf(alice), 2, "Alice balance preserved");
        assertEq(IERC721(address(diamond)).balanceOf(bob), 1, "Bob balance preserved");
        assertEq(IERC721(address(diamond)).ownerOf(1), alice, "Token 1 owner preserved");
        assertEq(IERC721(address(diamond)).ownerOf(2), alice, "Token 2 owner preserved");
        assertEq(IERC721(address(diamond)).ownerOf(3), bob, "Token 3 owner preserved");
        assertEq(IERC721Enumerable(address(diamond)).totalSupply(), 3, "Total supply preserved");

        // --- Phase 4: Verify V2 new behavior works ---
        assertEq(ERC721MintFacetV2(address(diamond)).mintVersion(), 2, "V2 version function");

        // V2 allows anyone to mint (no owner check)
        vm.prank(alice);
        ERC721MintFacetV2(address(diamond)).mint(alice); // token 4

        assertEq(IERC721(address(diamond)).ownerOf(4), alice);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 3);
    }

    function testUpgradeV2PublicMintEnforcesLimit() public {
        // Upgrade to V2
        ERC721MintFacetV2 mintFacetV2 = new ERC721MintFacetV2();

        FacetCut[] memory cuts = new FacetCut[](2);
        cuts[0] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Replace,
            functionSelectors: getERC721MintFacetV1Selectors()
        });
        bytes4[] memory newSels = new bytes4[](1);
        newSels[0] = ERC721MintFacetV2.mintVersion.selector;
        cuts[1] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Add,
            functionSelectors: newSels
        });
        IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");

        // Alice mints 5 tokens (the limit)
        vm.startPrank(alice);
        for (uint i = 0; i < 5; i++) {
            ERC721MintFacetV2(address(diamond)).mint(alice);
        }
        assertEq(IERC721(address(diamond)).balanceOf(alice), 5);

        // 6th mint should revert
        vm.expectRevert();
        ERC721MintFacetV2(address(diamond)).mint(alice);
        vm.stopPrank();
    }

    function testUpgradeV2AutoIncrementContinues() public {
        // Mint 3 with V1
        ERC721MintFacet(address(diamond)).mint(alice); // 1
        ERC721MintFacet(address(diamond)).mint(alice); // 2
        ERC721MintFacet(address(diamond)).mint(bob);   // 3

        // Upgrade to V2
        ERC721MintFacetV2 mintFacetV2 = new ERC721MintFacetV2();
        FacetCut[] memory cuts = new FacetCut[](1);
        cuts[0] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Replace,
            functionSelectors: getERC721MintFacetV1Selectors()
        });
        IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");

        // Next mint with V2 should continue from token ID 4
        vm.prank(charlie);
        ERC721MintFacetV2(address(diamond)).mint(charlie);
        assertEq(IERC721(address(diamond)).ownerOf(4), charlie, "Auto-increment continues after upgrade");
    }

    function testUpgradeLoupeReflectsNewFacet() public {
        // Before upgrade: mint facet is V1
        address v1Address = IDiamondLoupe(address(diamond)).facetAddress(
            bytes4(keccak256("mint(address)"))
        );
        assertEq(v1Address, address(mintFacet));

        // Upgrade
        ERC721MintFacetV2 mintFacetV2 = new ERC721MintFacetV2();
        FacetCut[] memory cuts = new FacetCut[](1);
        cuts[0] = FacetCut({
            facetAddress: address(mintFacetV2),
            action: FacetCutAction.Replace,
            functionSelectors: getERC721MintFacetV1Selectors()
        });
        IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");

        // After upgrade: mint facet is V2
        address v2Address = IDiamondLoupe(address(diamond)).facetAddress(
            bytes4(keccak256("mint(address)"))
        );
        assertEq(v2Address, address(mintFacetV2), "Loupe shows V2 facet");
        assertTrue(v2Address != v1Address, "V2 is a different address than V1");
    }

    // ============================================================
    //                    SELECTOR HELPERS
    // ============================================================

    function getERC721FacetSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](9);
        s[0] = IERC721.balanceOf.selector;
        s[1] = IERC721.ownerOf.selector;
        s[2] = bytes4(keccak256("safeTransferFrom(address,address,uint256,bytes)"));
        s[3] = bytes4(keccak256("safeTransferFrom(address,address,uint256)"));
        s[4] = IERC721.transferFrom.selector;
        s[5] = IERC721.approve.selector;
        s[6] = IERC721.setApprovalForAll.selector;
        s[7] = IERC721.getApproved.selector;
        s[8] = IERC721.isApprovedForAll.selector;
    }

    function getERC721MetadataFacetSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](4);
        s[0] = IERC721Metadata.name.selector;
        s[1] = IERC721Metadata.symbol.selector;
        s[2] = IERC721Metadata.tokenURI.selector;
        s[3] = ERC721MetadataFacet.setBaseURI.selector;
    }

    function getERC721EnumerableFacetSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](3);
        s[0] = IERC721Enumerable.totalSupply.selector;
        s[1] = IERC721Enumerable.tokenByIndex.selector;
        s[2] = IERC721Enumerable.tokenOfOwnerByIndex.selector;
    }

    function getERC721MintFacetV1Selectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](5);
        s[0] = bytes4(keccak256("mint(address)"));
        s[1] = bytes4(keccak256("safeMint(address)"));
        s[2] = bytes4(keccak256("safeMint(address,bytes)"));
        s[3] = ERC721MintFacet.mintWithId.selector;
        s[4] = ERC721MintFacet.burn.selector;
    }
}
