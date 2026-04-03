// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {LibERC721} from "../libraries/LibERC721.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";


contract ERC721MintFacet {

    function mint(address to) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._mintWithAutoId(to);
    }

    function safeMint(address to) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._safeMintWithAutoId(to, "");
    }

    function safeMint(address to, bytes calldata data) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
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
}
