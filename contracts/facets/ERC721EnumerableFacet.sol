// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {IERC721Enumerable} from "../interfaces/IERC721Enumerable.sol";

contract ERC721EnumerableFacet is IERC721Enumerable {
    function totalSupply() external view override returns (uint256) {
        return LibAppStorage.appStorage().allTokens.length;
    }

    function tokenByIndex(uint256 index) external view override returns (uint256) {
        AppStorage storage s = LibAppStorage.appStorage();
        if (index >= s.allTokens.length) {
            revert LibERC721.ERC721OutOfBoundsIndex(address(0), index);
        }
        return s.allTokens[index];
    }

    function tokenOfOwnerByIndex(address owner, uint256 index) external view override returns (uint256) {
        AppStorage storage s = LibAppStorage.appStorage();
        if (index >= s.balances[owner]) {
            revert LibERC721.ERC721OutOfBoundsIndex(owner, index);
        }
        return s.ownedTokens[owner][index];
    }
}
