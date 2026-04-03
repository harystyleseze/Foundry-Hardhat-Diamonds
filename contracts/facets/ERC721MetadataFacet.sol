// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";
import {IERC721Metadata} from "../interfaces/IERC721Metadata.sol";


contract ERC721MetadataFacet is IERC721Metadata {
    function name() external view override returns (string memory) {
        return LibAppStorage.appStorage().name;
    }

    function symbol() external view override returns (string memory) {
        return LibAppStorage.appStorage().symbol;
    }

    function tokenURI(uint256 tokenId) external view override returns (string memory) {
        LibERC721._requireOwned(tokenId);

        AppStorage storage s = LibAppStorage.appStorage();
        string memory base = s.baseURI;

        if (bytes(base).length > 0) {
            return string(abi.encodePacked(base, LibERC721._toString(tokenId)));
        }

        return "";
    }

    function setBaseURI(string calldata baseURI) external {
        LibDiamond.enforceIsContractOwner();
        LibAppStorage.appStorage().baseURI = baseURI;
    }
}
