// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract BorrowerFacetTest is DiamondTestBase {
    uint256 constant COLLATERAL = 50 ether;
    uint256 constant DURATION = 7 days;

    function testListForBorrow() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), address(diamond));
        (address lender,,, address borrower,, bool listed, bool borrowed) =
            BorrowerFacet(address(diamond)).getBorrowInfo(tokenId);
        assertEq(lender, alice);
        assertEq(borrower, address(0));
        assertTrue(listed);
        assertFalse(borrowed);
    }

    function testBorrowNFT() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), bob);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(bob), 0);
        (,,, address borrower,,, bool borrowed) =
            BorrowerFacet(address(diamond)).getBorrowInfo(tokenId);
        assertEq(borrower, bob);
        assertTrue(borrowed);
    }

    function testReturnNFT() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).returnNFT(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), alice);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(bob), COLLATERAL);
    }

    function testLiquidateExpiredBorrow() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        // Warp past the borrow duration
        vm.warp(block.timestamp + DURATION + 1);

        // Anyone can liquidate
        vm.prank(charlie);
        BorrowerFacet(address(diamond)).liquidateBorrow(tokenId);

        // Lender gets collateral, borrower keeps NFT
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), COLLATERAL);
        assertEq(IERC721(address(diamond)).ownerOf(tokenId), bob);
    }

    function testCannotLiquidateBeforeExpiry() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        vm.expectRevert();
        BorrowerFacet(address(diamond)).liquidateBorrow(tokenId);
    }

    function testOnlyBorrowerCanReturn() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        vm.prank(charlie);
        vm.expectRevert();
        BorrowerFacet(address(diamond)).returnNFT(tokenId);
    }

    function testCannotBorrowUnlistedToken() public {
        vm.prank(bob);
        vm.expectRevert();
        BorrowerFacet(address(diamond)).borrowNFT(999);
    }

    function testCannotListUnownedToken() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(bob);
        vm.expectRevert();
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);
    }

    function testCannotBorrowAlreadyBorrowed() public {
        uint256 tokenId = _mintNFT(alice);
        _giveERC20(bob, COLLATERAL);
        _giveERC20(charlie, COLLATERAL);

        vm.prank(alice);
        BorrowerFacet(address(diamond)).listForBorrow(tokenId, COLLATERAL, DURATION);

        vm.prank(bob);
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);

        vm.prank(charlie);
        vm.expectRevert();
        BorrowerFacet(address(diamond)).borrowNFT(tokenId);
    }
}
