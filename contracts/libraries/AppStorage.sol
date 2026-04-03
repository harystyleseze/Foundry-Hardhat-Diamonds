// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

// ============ Struct Definitions ============

struct StakeInfo {
    address owner;
    uint256 stakedAt;
    uint256 lastClaimedAt;
    uint256 accumulatedRewards;
}

struct Listing {
    address seller;
    uint256 price;
    bool active;
}

struct BorrowListing {
    address lender;
    uint256 collateralRequired;
    uint256 duration;
    address borrower;
    uint256 borrowStartTime;
    bool listed;
    bool borrowed;
}

struct TokenTraits {
    uint8 colorIndex;
    uint8 shapeIndex;
    uint8 patternIndex;
}

struct Proposal {
    address proposer;
    uint256 confirmations;
    uint256 createdAt;
    bool executed;
    bytes encodedCut;
}

// ============ AppStorage ============

struct AppStorage {
    // ============ ERC-721 Metadata ============
    string name;
    string symbol;
    string baseURI;

    // ============ Core ERC-721 ============
    mapping(uint256 => address) owners;
    mapping(address => uint256) balances;
    mapping(uint256 => address) tokenApprovals;
    mapping(address => mapping(address => bool)) operatorApprovals;

    // ============ ERC-721 Enumerable ============
    uint256[] allTokens;
    mapping(uint256 => uint256) allTokensIndex;
    mapping(address => mapping(uint256 => uint256)) ownedTokens;
    mapping(uint256 => uint256) ownedTokensIndex;

    // ============ Mint Control ============
    uint256 currentTokenId;
    uint256 maxSupply;

    // ============ ERC-20 Currency ============
    string erc20Name;
    string erc20Symbol;
    uint8 erc20Decimals;
    uint256 erc20TotalSupply;
    mapping(address => uint256) erc20Balances;
    mapping(address => mapping(address => uint256)) erc20Allowances;

    // ============ Staking ============
    uint256 rewardRatePerSecond;
    mapping(uint256 => StakeInfo) stakes;
    uint256 totalStaked;

    // ============ Multisig ============
    address[] signers;
    mapping(address => bool) isSigner;
    uint256 threshold;
    uint256 proposalCount;
    mapping(uint256 => Proposal) proposals;
    mapping(uint256 => mapping(address => bool)) proposalConfirmations;
    bool multisigExecuting;

    // ============ SVG / On-chain Metadata ============
    mapping(uint256 => TokenTraits) tokenTraits;
    string[] colorPalette;
    string[] shapeNames;
    string[] patternNames;

    // ============ Marketplace ============
    mapping(uint256 => Listing) listings;

    // ============ Borrowing ============
    mapping(uint256 => BorrowListing) borrowListings;
}

// ============ Storage Accessor ============

library LibAppStorage {
    bytes32 constant APP_STORAGE_POSITION = keccak256("erc721.app.storage");

    function appStorage() internal pure returns (AppStorage storage s) {
        bytes32 position = APP_STORAGE_POSITION;
        assembly {
            s.slot := position
        }
    }
}
