// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {IERC721} from "../interfaces/IERC721.sol";

contract ERC721Facet is IERC721 {
    function balanceOf(address owner) external view override returns (uint256) {
        if (owner == address(0)) revert LibERC721.ERC721InvalidOwner(address(0));
        return LibAppStorage.appStorage().balances[owner];
    }

    function ownerOf(uint256 tokenId) external view override returns (address) {
        return LibERC721._requireOwned(tokenId);
    }

    function transferFrom(address from, address to, uint256 tokenId) external override {
        address owner = LibERC721._requireOwned(tokenId);
        LibERC721._checkAuthorized(owner, msg.sender, tokenId);
        LibERC721._transfer(from, to, tokenId);
    }

    function safeTransferFrom(address from, address to, uint256 tokenId) external override {
        safeTransferFrom(from, to, tokenId, "");
    }

    function safeTransferFrom(
        address from,
        address to,
        uint256 tokenId,
        bytes memory data
    ) public override {
        address owner = LibERC721._requireOwned(tokenId);
        LibERC721._checkAuthorized(owner, msg.sender, tokenId);
        LibERC721._safeTransfer(from, to, tokenId, data);
    }

    function approve(address to, uint256 tokenId) external override {
        LibERC721._approve(to, tokenId, msg.sender);
    }

    function setApprovalForAll(address operator, bool approved) external override {
        LibERC721._setApprovalForAll(msg.sender, operator, approved);
    }

    function getApproved(uint256 tokenId) external view override returns (address) {
        LibERC721._requireOwned(tokenId);
        return LibAppStorage.appStorage().tokenApprovals[tokenId];
    }

    function isApprovedForAll(address owner, address operator) external view override returns (bool) {
        return LibAppStorage.appStorage().operatorApprovals[owner][operator];
    }
}
