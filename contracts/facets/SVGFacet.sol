// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, TokenTraits} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibSVG} from "../libraries/LibSVG.sol";

/// @title SVGFacet
/// @notice On-chain SVG art generation -- replaces MetadataFacet's tokenURI selector
contract SVGFacet {
    function tokenURI(uint256 tokenId) external view returns (string memory) {
        LibERC721._requireOwned(tokenId);
        AppStorage storage s = LibAppStorage.appStorage();
        TokenTraits memory traits = s.tokenTraits[tokenId];
        return LibSVG.buildTokenURI(tokenId, traits, s.colorPalette, s.shapeNames, s.patternNames);
    }
}
