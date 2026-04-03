// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {TokenTraits} from "./AppStorage.sol";

library LibSVG {
    string constant TABLE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    function buildTokenURI(
        uint256 tokenId,
        TokenTraits memory traits,
        string[] storage colorPalette,
        string[] storage shapeNames,
        string[] storage patternNames
    ) internal view returns (string memory) {
        string memory color = colorPalette.length > 0
            ? colorPalette[traits.colorIndex % colorPalette.length]
            : "#4ECDC4";
        string memory shapeName = shapeNames.length > 0
            ? shapeNames[traits.shapeIndex % shapeNames.length]
            : "circle";
        string memory patternName = patternNames.length > 0
            ? patternNames[traits.patternIndex % patternNames.length]
            : "solid";

        string memory svg = generateSVG(color, traits.shapeIndex, traits.patternIndex);
        string memory svgBase64 = base64Encode(bytes(svg));

        string memory json = string(abi.encodePacked(
            '{"name":"Diamond NFT #', toString(tokenId),
            '","description":"On-chain Diamond NFT with generative art"',
            ',"image":"data:image/svg+xml;base64,', svgBase64, '"',
            ',"attributes":[',
            '{"trait_type":"Color","value":"', color, '"},',
            '{"trait_type":"Shape","value":"', shapeName, '"},',
            '{"trait_type":"Pattern","value":"', patternName, '"}',
            ']}'
        ));

        return string(abi.encodePacked("data:application/json;base64,", base64Encode(bytes(json))));
    }

    function generateSVG(
        string memory color,
        uint8 shapeIndex,
        uint8 patternIndex
    ) internal pure returns (string memory) {
        string memory bg = patternIndex % 3 == 0
            ? "#1a1a2e"
            : patternIndex % 3 == 1 ? "#16213e" : "#0f3460";

        string memory shape = buildShape(color, shapeIndex);
        string memory pattern = buildPattern(patternIndex, color);

        return string(abi.encodePacked(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400">',
            '<rect width="400" height="400" fill="', bg, '"/>',
            pattern,
            shape,
            '<text x="200" y="380" text-anchor="middle" fill="white" font-size="14" font-family="monospace" opacity="0.6">Diamond NFT</text>',
            '</svg>'
        ));
    }

    function buildShape(string memory color, uint8 shapeIndex) internal pure returns (string memory) {
        uint8 idx = shapeIndex % 4;
        if (idx == 0) {
            return string(abi.encodePacked(
                '<circle cx="200" cy="180" r="80" fill="', color, '" opacity="0.9"/>',
                '<circle cx="200" cy="180" r="50" fill="', color, '" opacity="0.5"/>'
            ));
        } else if (idx == 1) {
            return string(abi.encodePacked(
                '<rect x="120" y="100" width="160" height="160" rx="10" fill="', color, '" opacity="0.9"/>',
                '<rect x="150" y="130" width="100" height="100" rx="5" fill="', color, '" opacity="0.5"/>'
            ));
        } else if (idx == 2) {
            return string(abi.encodePacked(
                '<polygon points="200,80 280,260 120,260" fill="', color, '" opacity="0.9"/>',
                '<polygon points="200,120 250,240 150,240" fill="', color, '" opacity="0.5"/>'
            ));
        } else {
            return string(abi.encodePacked(
                '<polygon points="200,80 280,140 280,220 200,280 120,220 120,140" fill="', color, '" opacity="0.9"/>',
                '<polygon points="200,120 250,160 250,210 200,250 150,210 150,160" fill="', color, '" opacity="0.5"/>'
            ));
        }
    }

    function buildPattern(uint8 patternIndex, string memory color) internal pure returns (string memory) {
        uint8 idx = patternIndex % 4;
        if (idx == 0) {
            return "";
        } else if (idx == 1) {
            return string(abi.encodePacked(
                '<line x1="0" y1="50" x2="400" y2="50" stroke="', color, '" stroke-width="1" opacity="0.2"/>',
                '<line x1="0" y1="150" x2="400" y2="150" stroke="', color, '" stroke-width="1" opacity="0.2"/>',
                '<line x1="0" y1="250" x2="400" y2="250" stroke="', color, '" stroke-width="1" opacity="0.2"/>',
                '<line x1="0" y1="350" x2="400" y2="350" stroke="', color, '" stroke-width="1" opacity="0.2"/>'
            ));
        } else if (idx == 2) {
            return string(abi.encodePacked(
                '<circle cx="50" cy="50" r="3" fill="', color, '" opacity="0.3"/>',
                '<circle cx="150" cy="100" r="3" fill="', color, '" opacity="0.3"/>',
                '<circle cx="250" cy="50" r="3" fill="', color, '" opacity="0.3"/>',
                '<circle cx="350" cy="100" r="3" fill="', color, '" opacity="0.3"/>',
                '<circle cx="100" cy="300" r="3" fill="', color, '" opacity="0.3"/>',
                '<circle cx="300" cy="300" r="3" fill="', color, '" opacity="0.3"/>'
            ));
        } else {
            return string(abi.encodePacked(
                '<defs><linearGradient id="g" x1="0%" y1="0%" x2="100%" y2="100%">',
                '<stop offset="0%" style="stop-color:', color, ';stop-opacity:0.1"/>',
                '<stop offset="100%" style="stop-color:', color, ';stop-opacity:0.3"/>',
                '</linearGradient></defs>',
                '<rect width="400" height="400" fill="url(#g)"/>'
            ));
        }
    }

    function base64Encode(bytes memory data) internal pure returns (string memory) {
        if (data.length == 0) return "";
        uint256 encodedLen = 4 * ((data.length + 2) / 3);
        bytes memory result = new bytes(encodedLen);
        bytes memory table = bytes(TABLE);

        uint256 dataPtr;
        uint256 resultPtr;
        assembly {
            dataPtr := add(data, 32)
            resultPtr := add(result, 32)
        }

        for (uint256 i = 0; i < data.length; i += 3) {
            uint256 a = uint8(data[i]);
            uint256 b = i + 1 < data.length ? uint8(data[i + 1]) : 0;
            uint256 c = i + 2 < data.length ? uint8(data[i + 2]) : 0;

            uint256 triple = (a << 16) | (b << 8) | c;

            result[i / 3 * 4] = table[(triple >> 18) & 0x3F];
            result[i / 3 * 4 + 1] = table[(triple >> 12) & 0x3F];
            result[i / 3 * 4 + 2] = i + 1 < data.length ? table[(triple >> 6) & 0x3F] : bytes1("=");
            result[i / 3 * 4 + 3] = i + 2 < data.length ? table[triple & 0x3F] : bytes1("=");
        }

        return string(result);
    }

    function toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) { digits++; temp /= 10; }
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + (value % 10)));
            value /= 10;
        }
        return string(buffer);
    }
}
