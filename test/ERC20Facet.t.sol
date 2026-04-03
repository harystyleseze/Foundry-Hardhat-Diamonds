// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract ERC20FacetTest is DiamondTestBase {
    function testERC20Metadata() public {
        assertEq(ERC20Facet(address(diamond)).erc20Name(), "DiamondCoin");
        assertEq(ERC20Facet(address(diamond)).erc20Symbol(), "DCOIN");
        assertEq(ERC20Facet(address(diamond)).erc20Decimals(), 18);
    }

    function testInitialSupply() public {
        assertEq(ERC20Facet(address(diamond)).erc20TotalSupply(), INITIAL_ERC20_SUPPLY);
        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(owner), INITIAL_ERC20_SUPPLY);
    }

    function testTransfer() public {
        ERC20Facet d = ERC20Facet(address(diamond));
        d.erc20Transfer(alice, 1000 ether);
        assertEq(d.erc20BalanceOf(alice), 1000 ether);
        assertEq(d.erc20BalanceOf(owner), INITIAL_ERC20_SUPPLY - 1000 ether);
    }

    function testTransferInsufficientBalance() public {
        vm.prank(alice);
        vm.expectRevert();
        ERC20Facet(address(diamond)).erc20Transfer(bob, 1);
    }

    function testTransferToZeroReverts() public {
        vm.expectRevert();
        ERC20Facet(address(diamond)).erc20Transfer(address(0), 100);
    }

    function testApproveAndTransferFrom() public {
        ERC20Facet d = ERC20Facet(address(diamond));
        d.erc20Transfer(alice, 1000 ether);

        vm.prank(alice);
        d.erc20Approve(bob, 500 ether);
        assertEq(d.erc20Allowance(alice, bob), 500 ether);

        vm.prank(bob);
        d.erc20TransferFrom(alice, charlie, 300 ether);
        assertEq(d.erc20BalanceOf(charlie), 300 ether);
        assertEq(d.erc20BalanceOf(alice), 700 ether);
        assertEq(d.erc20Allowance(alice, bob), 200 ether);
    }

    function testTransferFromInsufficientAllowance() public {
        ERC20Facet d = ERC20Facet(address(diamond));
        d.erc20Transfer(alice, 1000 ether);

        vm.prank(alice);
        d.erc20Approve(bob, 100 ether);

        vm.prank(bob);
        vm.expectRevert();
        d.erc20TransferFrom(alice, charlie, 200 ether);
    }

    function testMaxApprovalDoesNotDecrement() public {
        ERC20Facet d = ERC20Facet(address(diamond));
        d.erc20Transfer(alice, 1000 ether);

        vm.prank(alice);
        d.erc20Approve(bob, type(uint256).max);

        vm.prank(bob);
        d.erc20TransferFrom(alice, charlie, 100 ether);
        assertEq(d.erc20Allowance(alice, bob), type(uint256).max);
    }
}
