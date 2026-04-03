// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract FullIntegrationTest is DiamondTestBase {
    function testFullFlow_MintStakeEarnBuy() public {
        // 1. Mint NFTs
        uint256 nft1 = _mintNFT(alice);
        uint256 nft2 = _mintNFT(bob);

        // 2. Alice stakes her NFT
        vm.prank(alice);
        StakingFacet(address(diamond)).stake(nft1);

        // 3. Time passes, rewards accrue
        vm.warp(block.timestamp + 200);

        // 4. Alice claims rewards
        vm.prank(alice);
        StakingFacet(address(diamond)).claimRewards(nft1);
        uint256 aliceERC20 = ERC20Facet(address(diamond)).erc20BalanceOf(alice);
        assertEq(aliceERC20, 200 * REWARD_RATE);

        // 5. Alice unstakes
        vm.prank(alice);
        StakingFacet(address(diamond)).unstake(nft1);
        assertEq(IERC721(address(diamond)).ownerOf(nft1), alice);

        // 6. Bob lists his NFT on marketplace
        vm.prank(bob);
        MarketplaceFacet(address(diamond)).listForSale(nft2, 100 ether);

        // 7. Alice buys Bob's NFT with earned ERC20
        vm.prank(alice);
        MarketplaceFacet(address(diamond)).buyNFT(nft2);

        // 8. Verify final state
        assertEq(IERC721(address(diamond)).ownerOf(nft2), alice);
        assertEq(IERC721(address(diamond)).balanceOf(alice), 2); // nft1 + nft2
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(bob), 100 ether);
    }

    function testStakedNFTCannotBeListedOnMarketplace() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        // Alice no longer owns it (Diamond does), so listing should fail
        vm.prank(alice);
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).listForSale(tokenId, 100 ether);
    }

    function testMarketplaceListedNFTCannotBeStaked() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, 100 ether);

        // Alice no longer owns it (Diamond does), so staking should fail
        vm.prank(alice);
        vm.expectRevert();
        StakingFacet(address(diamond)).stake(tokenId);
    }

    function testBorrowListedNFTCannotBeMarketplaceListed() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, 50 ether, 7 days);

        // Alice no longer owns it, so marketplace listing should fail
        vm.prank(alice);
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).listForSale(tokenId, 100 ether);
    }

    function testBorrowAndReturnFlow() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, 100 ether);

        // Alice lists for borrow
        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, 50 ether, 7 days);

        // Bob borrows
        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);
        assertEq(IERC721(address(diamond)).ownerOf(tokenId), bob);

        // Bob returns
        vm.prank(bob);
        BorrowerFacet(address(diamond)).returnNFT(tokenId);
        assertEq(IERC721(address(diamond)).ownerOf(tokenId), alice);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(bob), 100 ether); // collateral returned
    }

    function testSVGTokenURIWorks() public {
        uint256 tokenId = _mintNFT(alice);
        string memory uri = SVGFacet(address(diamond)).tokenURI(tokenId);
        assertTrue(bytes(uri).length > 0);
    }

    function testERC721AndERC20CoexistInDiamond() public {
        // ERC721 works
        uint256 tokenId = _mintNFT(alice);
        assertEq(IERC721(address(diamond)).ownerOf(tokenId), alice);

        // ERC20 works
        _giveERC20(alice, 500 ether);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), 500 ether);

        // Both use the same Diamond address
        assertEq(IERC721(address(diamond)).balanceOf(alice), 1);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), 500 ether);
    }

    function testAllFacetsRegistered() public {
        address[] memory facets = IDiamondLoupe(address(diamond)).facetAddresses();
        // DiamondCut + Loupe + Ownership + ERC721 + Metadata + Enumerable
        // + MintV3 + ERC20 + Staking + Marketplace + Borrower + SVG = 12
        assertEq(facets.length, 12);
    }

    function testERC165Interfaces() public {
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721Metadata).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC721Enumerable).interfaceId));
        assertTrue(IERC165(address(diamond)).supportsInterface(type(IERC165).interfaceId));
    }
}
