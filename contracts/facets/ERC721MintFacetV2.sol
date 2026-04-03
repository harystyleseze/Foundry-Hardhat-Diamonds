// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";


contract ERC721MintFacetV2 {
    uint256 constant PUBLIC_MINT_LIMIT = 5;

    error MintLimitExceeded(address minter, uint256 currentBalance);

    function mint(address to) external returns (uint256 tokenId) {
        AppStorage storage s = LibAppStorage.appStorage();
        if (s.balances[to] >= PUBLIC_MINT_LIMIT) {
            revert MintLimitExceeded(to, s.balances[to]);
        }
        tokenId = LibERC721._mintWithAutoId(to);
    }

    function safeMint(address to) external returns (uint256 tokenId) {
        AppStorage storage s = LibAppStorage.appStorage();
        if (s.balances[to] >= PUBLIC_MINT_LIMIT) {
            revert MintLimitExceeded(to, s.balances[to]);
        }
        tokenId = LibERC721._safeMintWithAutoId(to, "");
    }

    function safeMint(address to, bytes calldata data) external returns (uint256 tokenId) {
        AppStorage storage s = LibAppStorage.appStorage();
        if (s.balances[to] >= PUBLIC_MINT_LIMIT) {
            revert MintLimitExceeded(to, s.balances[to]);
        }
        tokenId = LibERC721._safeMintWithAutoId(to, data);
    }

    function mintWithId(address to, uint256 tokenId) external {
        LibDiamond.enforceIsContractOwner();
        LibERC721._mint(to, tokenId);
    }

    function burn(uint256 tokenId) external {
        LibDiamond.enforceIsContractOwner();
        LibERC721._burn(tokenId);
    }

    function mintVersion() external pure returns (uint256) {
        return 2;
    }
}
