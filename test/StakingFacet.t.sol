// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract StakingFacetTest is DiamondTestBase {
    function testStakeTransfersNFTToDiamond() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), address(diamond));
        assertEq(IERC721(address(diamond)).balanceOf(alice), 0);
    }

    function testUnstakeReturnsNFT() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.prank(alice);
        StakingFacet(address(diamond)).unstake(tokenId);

        assertEq(IERC721(address(diamond)).ownerOf(tokenId), alice);
    }

    function testCalculateRewardsLinear() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.warp(block.timestamp + 100);
        uint256 rewards = StakingFacet(address(diamond)).calculateRewards(tokenId);
        assertEq(rewards, 100 * REWARD_RATE);
    }

    function testClaimRewardsMintsERC20() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.warp(block.timestamp + 60);

        vm.prank(alice);
        StakingFacet(address(diamond)).claimRewards(tokenId);

        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), 60 * REWARD_RATE);
    }

    function testUnstakeClaimsPendingRewards() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.warp(block.timestamp + 30);

        vm.prank(alice);
        StakingFacet(address(diamond)).unstake(tokenId);

        assertEq(ERC20Facet(address(diamond)).erc20BalanceOf(alice), 30 * REWARD_RATE);
    }

    function testOnlyStakerCanUnstake() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.prank(bob);
        vm.expectRevert();
        StakingFacet(address(diamond)).unstake(tokenId);
    }

    function testOnlyStakerCanClaim() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        vm.prank(bob);
        vm.expectRevert();
        StakingFacet(address(diamond)).claimRewards(tokenId);
    }

    function testCannotStakeUnownedToken() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(bob);
        vm.expectRevert();
        StakingFacet(address(diamond)).stake(tokenId);
    }

    function testGetStakeInfo() public {
        uint256 tokenId = _mintNFT(alice);

        vm.prank(alice);
        StakingFacet(address(diamond)).stake(tokenId);

        (address stakeOwner, uint256 stakedAt,,) =
            StakingFacet(address(diamond)).getStakeInfo(tokenId);
        assertEq(stakeOwner, alice);
        assertGt(stakedAt, 0);
    }
}
