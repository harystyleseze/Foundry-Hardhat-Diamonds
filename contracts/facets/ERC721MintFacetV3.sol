// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, TokenTraits} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";

/// @title ERC721MintFacetV3
/// @notice Mint with on-chain trait assignment for SVG generation
contract ERC721MintFacetV3 {
    function mint(address to) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._mintWithAutoId(to);
        _assignTraits(tokenId);
    }

    function safeMint(address to) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._safeMintWithAutoId(to, "");
        _assignTraits(tokenId);
    }

    function safeMint(address to, bytes calldata data) external returns (uint256 tokenId) {
        LibDiamond.enforceIsContractOwner();
        tokenId = LibERC721._safeMintWithAutoId(to, data);
        _assignTraits(tokenId);
    }

    function mintWithId(address to, uint256 tokenId) external {
        LibDiamond.enforceIsContractOwner();
        LibERC721._mint(to, tokenId);
        _assignTraits(tokenId);
    }

    function burn(uint256 tokenId) external {
        LibDiamond.enforceIsContractOwner();
        LibERC721._burn(tokenId);
    }

    function _assignTraits(uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();
        uint256 seed = uint256(keccak256(abi.encodePacked(
            tokenId, block.timestamp, block.prevrandao, msg.sender
        )));

        uint8 colorLen = s.colorPalette.length > 0 ? uint8(s.colorPalette.length) : 1;
        uint8 shapeLen = s.shapeNames.length > 0 ? uint8(s.shapeNames.length) : 4;
        uint8 patternLen = s.patternNames.length > 0 ? uint8(s.patternNames.length) : 4;

        s.tokenTraits[tokenId] = TokenTraits({
            colorIndex: uint8(seed % colorLen),
            shapeIndex: uint8((seed >> 8) % shapeLen),
            patternIndex: uint8((seed >> 16) % patternLen)
        });
    }
}
