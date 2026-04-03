// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, Listing} from "../libraries/AppStorage.sol";
import {LibERC721} from "../libraries/LibERC721.sol";
import {LibERC20} from "../libraries/LibERC20.sol";

/// @title MarketplaceFacet
/// @notice Buy and sell NFTs priced in the Diamond's ERC20 currency
contract MarketplaceFacet {
    error NotTokenOwner();
    error NotSeller();
    error ListingNotActive();
    error AlreadyListed();
    error PriceMustBeGreaterThanZero();

    event Listed(uint256 indexed tokenId, address indexed seller, uint256 price);
    event ListingCancelled(uint256 indexed tokenId, address indexed seller);
    event Sale(uint256 indexed tokenId, address indexed seller, address indexed buyer, uint256 price);

    function listForSale(uint256 tokenId, uint256 price) external {
        AppStorage storage s = LibAppStorage.appStorage();
        if (LibERC721._ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (s.listings[tokenId].active) revert AlreadyListed();
        if (price == 0) revert PriceMustBeGreaterThanZero();

        // Escrow NFT in Diamond
        LibERC721._transfer(msg.sender, address(this), tokenId);

        s.listings[tokenId] = Listing({
            seller: msg.sender,
            price: price,
            active: true
        });

        emit Listed(tokenId, msg.sender, price);
    }

    function cancelListing(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        Listing storage listing = s.listings[tokenId];
        if (!listing.active) revert ListingNotActive();
        if (listing.seller != msg.sender) revert NotSeller();

        address seller = listing.seller;
        delete s.listings[tokenId];

        // Return NFT to seller
        LibERC721._transfer(address(this), seller, tokenId);

        emit ListingCancelled(tokenId, seller);
    }

    function buyNFT(uint256 tokenId) external {
        AppStorage storage s = LibAppStorage.appStorage();
        Listing storage listing = s.listings[tokenId];
        if (!listing.active) revert ListingNotActive();

        address seller = listing.seller;
        uint256 price = listing.price;
        delete s.listings[tokenId];

        // Buyer pays seller in ERC20
        LibERC20._transfer(msg.sender, seller, price);

        // Transfer NFT to buyer
        LibERC721._transfer(address(this), msg.sender, tokenId);

        emit Sale(tokenId, seller, msg.sender, price);
    }

    function getListingInfo(uint256 tokenId) external view returns (
        address seller,
        uint256 price,
        bool active
    ) {
        Listing storage l = LibAppStorage.appStorage().listings[tokenId];
        return (l.seller, l.price, l.active);
    }
}
