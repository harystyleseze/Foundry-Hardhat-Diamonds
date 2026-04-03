// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

struct AppStorage {
    // ============ Metadata ============
    string name;
    string symbol;
    string baseURI;

    // ============ Core ERC-721 ============
    mapping(uint256 => address) owners;
    mapping(address => uint256) balances;
    mapping(uint256 => address) tokenApprovals;
    mapping(address => mapping(address => bool)) operatorApprovals;

    // ============ Enumerable ============
    uint256[] allTokens;
    mapping(uint256 => uint256) allTokensIndex;
    mapping(address => mapping(uint256 => uint256)) ownedTokens;
    mapping(uint256 => uint256) ownedTokensIndex;

    // ============ Mint Control ============
    uint256 currentTokenId;
    uint256 maxSupply;

}

library LibAppStorage {
    bytes32 constant APP_STORAGE_POSITION = keccak256("erc721.app.storage");

    function appStorage() internal pure returns (AppStorage storage s) {
        bytes32 position = APP_STORAGE_POSITION;
        assembly {
            s.slot := position
        }
    }
}
