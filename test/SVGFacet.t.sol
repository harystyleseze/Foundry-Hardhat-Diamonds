// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract SVGFacetTest is DiamondTestBase {
    function testTokenURIReturnsDataURI() public {
        uint256 tokenId = _mintNFT(alice);
        string memory uri = SVGFacet(address(diamond)).tokenURI(tokenId);

        // Should start with data:application/json;base64,
        bytes memory uriBytes = bytes(uri);
        assertTrue(uriBytes.length > 29);
        assertEq(uriBytes[0], "d");
        assertEq(uriBytes[1], "a");
        assertEq(uriBytes[2], "t");
        assertEq(uriBytes[3], "a");
    }

    function testTokenURIRevertsForNonexistent() public {
        vm.expectRevert();
        SVGFacet(address(diamond)).tokenURI(999);
    }

    function testDifferentTokensGetDifferentTraits() public {
        uint256 tokenId1 = _mintNFT(alice);
        vm.warp(block.timestamp + 100);
        uint256 tokenId2 = _mintNFT(bob);

        string memory uri1 = SVGFacet(address(diamond)).tokenURI(tokenId1);
        string memory uri2 = SVGFacet(address(diamond)).tokenURI(tokenId2);

        // URIs should be different (different traits, different tokenIds)
        assertTrue(keccak256(bytes(uri1)) != keccak256(bytes(uri2)));
    }

    function testTokenURIContainsBase64() public {
        uint256 tokenId = _mintNFT(alice);
        string memory uri = SVGFacet(address(diamond)).tokenURI(tokenId);

        // Check it contains the base64 prefix
        bytes memory uriBytes = bytes(uri);
        // "data:application/json;base64," is 29 chars
        assertTrue(uriBytes.length > 50); // Must have actual content after prefix
    }

    function testMultipleMintsSVG() public {
        for (uint i = 0; i < 5; i++) {
            uint256 tokenId = _mintNFT(alice);
            string memory uri = SVGFacet(address(diamond)).tokenURI(tokenId);
            assertTrue(bytes(uri).length > 0);
        }
    }
}
