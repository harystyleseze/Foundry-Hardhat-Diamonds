// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, StakeInfo} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibERC20} from "../libraries/LibERC20.sol";

/// @title StakingFacet
/// @notice Stake NFTs to earn ERC20 rewards over time
contract StakingFacet {
    error NotStakeOwner();
    error TokenNotStaked();
    error TokenAlreadyStaked();

    event Staked(address indexed owner, uint256 indexed tokenId);
    event Unstaked(address indexed owner, uint256 indexed tokenId, uint256 rewards);
    event RewardsClaimed(address indexed owner, uint256 indexed tokenId, uint256 rewards);

    function stake(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();

        address tokenOwner = LibERC721._requireOwned(tokenId);
        LibERC721._checkAuthorized(tokenOwner, msg.sender, tokenId);

        // Transfer NFT to Diamond (escrow)
        LibERC721._transfer(msg.sender, address(this), tokenId);

        s.stakes[tokenId] = StakeInfo({
            owner: msg.sender,
            stakedAt: block.timestamp,
            lastClaimedAt: block.timestamp,
            accumulatedRewards: 0
        });
        s.totalStaked += 1;

        emit Staked(msg.sender, tokenId);
    }

    function unstake(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        StakeInfo storage info = s.stakes[tokenId];
        if (info.owner == address(0)) revert TokenNotStaked();
        if (info.owner != msg.sender) revert NotStakeOwner();

        // Claim pending rewards
        uint256 rewards = _calculatePendingRewards(tokenId);
        if (rewards > 0) {
            LibERC20._mint(msg.sender, rewards);
        }

        // Transfer NFT back to owner
        LibERC721._transfer(address(this), msg.sender, tokenId);

        s.totalStaked -= 1;
        delete s.stakes[tokenId];

        emit Unstaked(msg.sender, tokenId, rewards);
    }

    function claimRewards(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        StakeInfo storage info = s.stakes[tokenId];
        if (info.owner == address(0)) revert TokenNotStaked();
        if (info.owner != msg.sender) revert NotStakeOwner();

        uint256 rewards = _calculatePendingRewards(tokenId);
        if (rewards > 0) {
            LibERC20._mint(msg.sender, rewards);
        }

        info.lastClaimedAt = block.timestamp;
        info.accumulatedRewards = 0;

        emit RewardsClaimed(msg.sender, tokenId, rewards);
    }

    function calculateRewards(uint256 tokenId) external view returns (uint256) {
        return _calculatePendingRewards(tokenId);
    }

    function getStakeInfo(uint256 tokenId) external view returns (
        address owner,
        uint256 stakedAt,
        uint256 lastClaimedAt,
        uint256 pendingRewards
    ) {
        AppStorage storage s = LibAppStorage.appStorage();
        StakeInfo storage info = s.stakes[tokenId];
        owner = info.owner;
        stakedAt = info.stakedAt;
        lastClaimedAt = info.lastClaimedAt;
        pendingRewards = _calculatePendingRewards(tokenId);
    }

    function _calculatePendingRewards(uint256 tokenId) internal view returns (uint256) {
        AppStorage storage s = LibAppStorage.appStorage();
        StakeInfo storage info = s.stakes[tokenId];
        if (info.owner == address(0)) return 0;
        uint256 elapsed = block.timestamp - info.lastClaimedAt;
        return (elapsed * s.rewardRatePerSecond) + info.accumulatedRewards;
    }
}
