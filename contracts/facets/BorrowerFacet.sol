// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, BorrowListing} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibERC20} from "../libraries/LibERC20.sol";

/// @title BorrowerFacet
/// @notice Borrow NFTs with ERC20 collateral for a set duration
contract BorrowerFacet {
    error NotTokenOwner();
    error NotListed();
    error AlreadyBorrowed();
    error NotBorrower();
    error BorrowNotExpired();
    error NotBorrowed();
    error AlreadyListed();

    event ListedForBorrow(uint256 indexed tokenId, address indexed lender, uint256 collateral, uint256 duration);
    event Borrowed(uint256 indexed tokenId, address indexed borrower);
    event Returned(uint256 indexed tokenId, address indexed borrower);
    event BorrowLiquidated(uint256 indexed tokenId, address indexed lender, uint256 collateral);

    function listForBorrow(uint256 tokenId, uint256 collateral, uint256 duration) external {
        AppStorage storage s = LibAppStorage.appStorage();
        if (LibERC721._ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (s.borrowListings[tokenId].listed) revert AlreadyListed();

        // Escrow NFT in Diamond
        LibERC721._transfer(msg.sender, address(this), tokenId);

        s.borrowListings[tokenId] = BorrowListing({
            lender: msg.sender,
            collateralRequired: collateral,
            duration: duration,
            borrower: address(0),
            borrowStartTime: 0,
            listed: true,
            borrowed: false
        });

        emit ListedForBorrow(tokenId, msg.sender, collateral, duration);
    }

    function borrowNFT(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        BorrowListing storage listing = s.borrowListings[tokenId];
        if (!listing.listed) revert NotListed();
        if (listing.borrowed) revert AlreadyBorrowed();

        // Take ERC20 collateral from borrower
        LibERC20._transfer(msg.sender, address(this), listing.collateralRequired);

        // Transfer NFT to borrower
        LibERC721._transfer(address(this), msg.sender, tokenId);

        listing.borrower = msg.sender;
        listing.borrowStartTime = block.timestamp;
        listing.borrowed = true;

        emit Borrowed(tokenId, msg.sender);
    }

    function returnNFT(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        BorrowListing storage listing = s.borrowListings[tokenId];
        if (!listing.borrowed) revert NotBorrowed();
        if (listing.borrower != msg.sender) revert NotBorrower();

        // Return NFT to lender
        LibERC721._transfer(msg.sender, listing.lender, tokenId);

        // Return collateral to borrower
        LibERC20._transfer(address(this), msg.sender, listing.collateralRequired);

        delete s.borrowListings[tokenId];

        emit Returned(tokenId, msg.sender);
    }

    function liquidateBorrow(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        BorrowListing storage listing = s.borrowListings[tokenId];
        if (!listing.borrowed) revert NotBorrowed();
        if (block.timestamp < listing.borrowStartTime + listing.duration) {
            revert BorrowNotExpired();
        }

        address lender = listing.lender;
        uint256 collateral = listing.collateralRequired;

        // Lender gets collateral as compensation (borrower keeps NFT)
        LibERC20._transfer(address(this), lender, collateral);

        delete s.borrowListings[tokenId];

        emit BorrowLiquidated(tokenId, lender, collateral);
    }

    function getBorrowInfo(uint256 tokenId) external view returns (
        address lender,
        uint256 collateralRequired,
        uint256 duration,
        address borrower,
        uint256 borrowStartTime,
        bool listed,
        bool borrowed
    ) {
        BorrowListing storage l = LibAppStorage.appStorage().borrowListings[tokenId];
        return (l.lender, l.collateralRequired, l.duration, l.borrower, l.borrowStartTime, l.listed, l.borrowed);
    }
}
