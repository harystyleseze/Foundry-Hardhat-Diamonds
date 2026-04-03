// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract MarketplaceFacetTest is DiamondTestBase {
    uint256 constant PRICE = 100 ether;

    function testListForSale() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), address(diamond));
        (address seller, uint256 price, bool active) =
            MarketplaceFacet(address(diamond)).getListingInfo(tokenId);
        assertEq(seller, alice);
        assertEq(price, PRICE);
        assertTrue(active);
    }

    function testBuyNFT() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, PRICE);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);

        vm.prank(bob);
        MarketplaceFacet(address(diamond)).buyNFT(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), bob);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), PRICE);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(bob), 0);
    }

    function testCancelListing() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).cancelListing(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), alice);
        (,, bool active) = MarketplaceFacet(address(diamond)).getListingInfo(tokenId);
        assertFalse(active);
    }

    function testOnlySellerCanCancel() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);

        vm.prank(bob);
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).cancelListing(tokenId);
    }

    function testCannotBuyInactiveListing() public {
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).buyNFT(999);
    }

    function testCannotListUnownedToken() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(bob);
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);
    }

    function testCannotListWithZeroPrice() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).listForSale(tokenId, 0);
    }

    function testBuyerNeedsEnoughERC20() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        MarketplaceFacet(address(diamond)).listForSale(tokenId, PRICE);

        vm.prank(bob); // Bob has 0 ERC20
        vm.expectRevert();
        MarketplaceFacet(address(diamond)).buyNFT(tokenId);
    }
}
