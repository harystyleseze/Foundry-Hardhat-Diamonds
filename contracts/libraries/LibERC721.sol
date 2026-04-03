// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "./AppStorage.sol";
import {IERC721Receiver} from "../interfaces/IERC721Receiver.sol";

library LibERC721 {
    // ============ Custom Errors ============

    error ERC721InvalidOwner(address owner);
    error ERC721NonexistentToken(uint256 tokenId);
    error ERC721IncorrectOwner(address sender, uint256 tokenId, address owner);
    error ERC721InvalidSender(address sender);
    error ERC721InvalidReceiver(address receiver);
    error ERC721InsufficientApproval(address operator, uint256 tokenId);
    error ERC721InvalidApprover(address approver);
    error ERC721InvalidOperator(address operator);
    error ERC721OutOfBoundsIndex(address owner, uint256 index);
    error ERC721MaxSupplyReached();
    error ERC721TokenAlreadyMinted(uint256 tokenId);

    // ============ Events ============

    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);
    event Approval(address indexed owner, address indexed approved, uint256 indexed tokenId);
    event ApprovalForAll(address indexed owner, address indexed operator, bool approved);

    // ============ Internal View Functions ============

    function _ownerOf(uint256 tokenId) internal view returns (address) {
        return LibAppStorage.appStorage().owners[tokenId];
    }

    function _exists(uint256 tokenId) internal view returns (bool) {
        return _ownerOf(tokenId) != address(0);
    }

    function _requireOwned(uint256 tokenId) internal view returns (address owner) {
        owner = _ownerOf(tokenId);
        if (owner == address(0)) revert ERC721NonexistentToken(tokenId);
    }

    function _isAuthorized(address owner, address spender, uint256 tokenId) internal view returns (bool) {
        AppStorage storage s = LibAppStorage.appStorage();
        return spender != address(0) && (
            spender == owner ||
            s.operatorApprovals[owner][spender] ||
            s.tokenApprovals[tokenId] == spender
        );
    }

    function _checkAuthorized(address owner, address spender, uint256 tokenId) internal view {
        if (!_isAuthorized(owner, spender, tokenId)) {
            if (owner == address(0)) {
                revert ERC721NonexistentToken(tokenId);
            } else {
                revert ERC721InsufficientApproval(spender, tokenId);
            }
        }
    }

    // ============ Approval Logic ============

    function _approve(address to, uint256 tokenId, address auth) internal {
        _approve(to, tokenId, auth, true);
    }

    function _approve(address to, uint256 tokenId, address auth, bool emitEvent) internal {
        AppStorage storage s = LibAppStorage.appStorage();

        if (emitEvent || auth != address(0)) {
            address owner = _requireOwned(tokenId);

            if (auth != address(0) && owner != auth && !s.operatorApprovals[owner][auth]) {
                revert ERC721InvalidApprover(auth);
            }

            if (emitEvent) {
                emit Approval(owner, to, tokenId);
            }
        }

        s.tokenApprovals[tokenId] = to;
    }

    function _setApprovalForAll(address owner, address operator, bool approved) internal {
        if (operator == address(0)) revert ERC721InvalidOperator(operator);
        AppStorage storage s = LibAppStorage.appStorage();
        s.operatorApprovals[owner][operator] = approved;
        emit ApprovalForAll(owner, operator, approved);
    }

    // ============ Transfer Logic ============

    function _transfer(address from, address to, uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();

        address previousOwner = _requireOwned(tokenId);
        if (previousOwner != from) {
            revert ERC721IncorrectOwner(from, tokenId, previousOwner);
        }

        if (to == address(0)) revert ERC721InvalidReceiver(address(0));

        // Clear single-token approval
        _approve(address(0), tokenId, address(0), false);

        // Remove from old owner's enumeration (before balance change)
        _removeTokenFromOwnerEnumeration(from, tokenId);

        // Update balances and ownership
        unchecked {
            s.balances[from] -= 1;
            s.balances[to] += 1;
        }
        s.owners[tokenId] = to;

        // Add to new owner's enumeration (after balance change)
        _addTokenToOwnerEnumeration(to, tokenId);

        emit Transfer(from, to, tokenId);
    }

    function _safeTransfer(address from, address to, uint256 tokenId, bytes memory data) internal {
        _transfer(from, to, tokenId);
        _checkOnERC721Received(from, to, tokenId, data);
    }

    // ============ Mint Logic ============

    function _mint(address to, uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();

        if (to == address(0)) revert ERC721InvalidReceiver(address(0));
        if (_exists(tokenId)) revert ERC721TokenAlreadyMinted(tokenId);
        if (s.maxSupply > 0 && s.allTokens.length >= s.maxSupply) {
            revert ERC721MaxSupplyReached();
        }

        // Update balances and ownership
        unchecked {
            s.balances[to] += 1;
        }
        s.owners[tokenId] = to;

        // Update enumerable indexes (after balance change)
        _addTokenToAllEnumeration(tokenId);
        _addTokenToOwnerEnumeration(to, tokenId);

        emit Transfer(address(0), to, tokenId);
    }

    function _safeMint(address to, uint256 tokenId, bytes memory data) internal {
        _mint(to, tokenId);
        _checkOnERC721Received(address(0), to, tokenId, data);
    }

    function _mintWithAutoId(address to) internal returns (uint256 tokenId) {
        AppStorage storage s = LibAppStorage.appStorage();
        s.currentTokenId += 1;
        tokenId = s.currentTokenId;
        _mint(to, tokenId);
    }

    function _safeMintWithAutoId(address to, bytes memory data) internal returns (uint256 tokenId) {
        AppStorage storage s = LibAppStorage.appStorage();
        s.currentTokenId += 1;
        tokenId = s.currentTokenId;
        _safeMint(to, tokenId, data);
    }

    // ============ Burn Logic ============

    function _burn(uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();

        address owner = _requireOwned(tokenId);

        _approve(address(0), tokenId, address(0), false);

        // Remove from enumeration (before balance change)
        _removeTokenFromOwnerEnumeration(owner, tokenId);
        _removeTokenFromAllEnumeration(tokenId);

        unchecked {
            s.balances[owner] -= 1;
        }
        delete s.owners[tokenId];

        emit Transfer(owner, address(0), tokenId);
    }

    // ============ Safe Transfer Callback ============

    function _checkOnERC721Received(
        address from,
        address to,
        uint256 tokenId,
        bytes memory data
    ) internal {
        if (to.code.length > 0) {
            try IERC721Receiver(to).onERC721Received(msg.sender, from, tokenId, data) returns (bytes4 retval) {
                if (retval != IERC721Receiver.onERC721Received.selector) {
                    revert ERC721InvalidReceiver(to);
                }
            } catch (bytes memory reason) {
                if (reason.length == 0) {
                    revert ERC721InvalidReceiver(to);
                } else {
                    assembly {
                        revert(add(32, reason), mload(reason))
                    }
                }
            }
        }
    }

    // ============ Enumerable Helpers ============

    function _addTokenToAllEnumeration(uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();
        s.allTokensIndex[tokenId] = s.allTokens.length;
        s.allTokens.push(tokenId);
    }

    function _removeTokenFromAllEnumeration(uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();

        uint256 lastTokenIndex = s.allTokens.length - 1;
        uint256 tokenIndex = s.allTokensIndex[tokenId];

        if (tokenIndex != lastTokenIndex) {
            uint256 lastTokenId = s.allTokens[lastTokenIndex];
            s.allTokens[tokenIndex] = lastTokenId;
            s.allTokensIndex[lastTokenId] = tokenIndex;
        }

        s.allTokens.pop();
        delete s.allTokensIndex[tokenId];
    }

    function _addTokenToOwnerEnumeration(address to, uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();
        // Called AFTER balances[to] has been incremented
        uint256 newIndex = s.balances[to] - 1;
        s.ownedTokens[to][newIndex] = tokenId;
        s.ownedTokensIndex[tokenId] = newIndex;
    }

    function _removeTokenFromOwnerEnumeration(address from, uint256 tokenId) internal {
        AppStorage storage s = LibAppStorage.appStorage();
        // Called BEFORE balances[from] is decremented
        uint256 lastTokenIndex = s.balances[from] - 1;
        uint256 tokenIndex = s.ownedTokensIndex[tokenId];

        if (tokenIndex != lastTokenIndex) {
            uint256 lastTokenId = s.ownedTokens[from][lastTokenIndex];
            s.ownedTokens[from][tokenIndex] = lastTokenId;
            s.ownedTokensIndex[lastTokenId] = tokenIndex;
        }

        delete s.ownedTokens[from][lastTokenIndex];
        delete s.ownedTokensIndex[tokenId];
    }

    // ============ Utility ============

    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
