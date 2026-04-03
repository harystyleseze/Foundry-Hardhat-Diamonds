// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";
import {LibERC20} from "../libraries/LibERC20.sol";

/// @title ERC20Facet
/// @notice ERC-20 currency functions (prefixed to avoid selector collision with ERC-721)
contract ERC20Facet {
    function erc20Name() external view returns (string memory) {
        return LibAppStorage.appStorage().erc20Name;
    }

    function erc20Symbol() external view returns (string memory) {
        return LibAppStorage.appStorage().erc20Symbol;
    }

    function erc20Decimals() external view returns (uint8) {
        return LibAppStorage.appStorage().erc20Decimals;
    }

    function erc20TotalSupply() external view returns (uint256) {
        return LibAppStorage.appStorage().erc20TotalSupply;
    }

    function erc20BalanceOf(address account) external view returns (uint256) {
        return LibAppStorage.appStorage().erc20Balances[account];
    }

    function erc20Transfer(address to, uint256 amount) external returns (bool) {
        LibERC20._transfer(msg.sender, to, amount);
        return true;
    }

    function erc20Approve(address spender, uint256 amount) external returns (bool) {
        LibERC20._approve(msg.sender, spender, amount);
        return true;
    }

    function erc20Allowance(address owner, address spender) external view returns (uint256) {
        return LibAppStorage.appStorage().erc20Allowances[owner][spender];
    }

    function erc20TransferFrom(address from, address to, uint256 amount) external returns (bool) {
        LibERC20._spendAllowance(from, msg.sender, amount);
        LibERC20._transfer(from, to, amount);
        return true;
    }
}
