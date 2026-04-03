// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";
import {LibERC20} from "../libraries/LibERC20.sol";
import {IERC721} from "../interfaces/IERC721.sol";
import {IERC721Metadata} from "../interfaces/IERC721Metadata.sol";
import {IERC721Enumerable} from "../interfaces/IERC721Enumerable.sol";
import {IDiamondLoupe} from "../interfaces/IDiamondLoupe.sol";
import {IDiamondCut} from "../interfaces/IDiamondCut.sol";
import {IERC165} from "../interfaces/IERC165.sol";
import {IERC173} from "../interfaces/IERC173.sol";

/// @title FullUpgradeInit
/// @notice Combined init: ERC721 + ERC20 + Staking + SVG palettes + initial ERC20 mint
contract FullUpgradeInit {
    function init(
        string memory _nftName,
        string memory _nftSymbol,
        uint256 _maxSupply,
        string memory _erc20Name,
        string memory _erc20Symbol,
        uint256 _initialERC20Supply,
        address _treasury,
        uint256 _rewardRate
    ) external {
        // ERC-165 interfaces
        LibDiamond.DiamondStorage storage ds = LibDiamond.diamondStorage();
        ds.supportedInterfaces[type(IERC165).interfaceId] = true;
        ds.supportedInterfaces[type(IDiamondCut).interfaceId] = true;
        ds.supportedInterfaces[type(IDiamondLoupe).interfaceId] = true;
        ds.supportedInterfaces[type(IERC173).interfaceId] = true;
        ds.supportedInterfaces[type(IERC721).interfaceId] = true;
        ds.supportedInterfaces[type(IERC721Metadata).interfaceId] = true;
        ds.supportedInterfaces[type(IERC721Enumerable).interfaceId] = true;

        AppStorage storage s = LibAppStorage.appStorage();

        // ERC-721 metadata
        s.name = _nftName;
        s.symbol = _nftSymbol;
        s.maxSupply = _maxSupply;

        // ERC-20 config
        s.erc20Name = _erc20Name;
        s.erc20Symbol = _erc20Symbol;
        s.erc20Decimals = 18;

        // Mint initial ERC20 to treasury
        if (_initialERC20Supply > 0 && _treasury != address(0)) {
            LibERC20._mint(_treasury, _initialERC20Supply);
        }

        // Staking reward rate
        s.rewardRatePerSecond = _rewardRate;

        // SVG palettes
        s.colorPalette.push("#FF6B6B");
        s.colorPalette.push("#4ECDC4");
        s.colorPalette.push("#45B7D1");
        s.colorPalette.push("#96CEB4");
        s.colorPalette.push("#FFEAA7");
        s.colorPalette.push("#DDA0DD");
        s.colorPalette.push("#98D8C8");
        s.colorPalette.push("#F7DC6F");

        s.shapeNames.push("Circle");
        s.shapeNames.push("Square");
        s.shapeNames.push("Triangle");
        s.shapeNames.push("Hexagon");

        s.patternNames.push("Solid");
        s.patternNames.push("Striped");
        s.patternNames.push("Dotted");
        s.patternNames.push("Gradient");
    }
}
