// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "./AppStorage.sol";

library LibERC20 {
    error ERC20InsufficientBalance(address sender, uint256 balance, uint256 needed);
    error ERC20InvalidSender(address sender);
    error ERC20InvalidReceiver(address receiver);
    error ERC20InsufficientAllowance(address spender, uint256 allowance, uint256 needed);
    error ERC20InvalidApprover(address approver);
    error ERC20InvalidSpender(address spender);

    event ERC20Transfer(address indexed from, address indexed to, uint256 value);
    event ERC20Approval(address indexed owner, address indexed spender, uint256 value);

    function _transfer(address from, address to, uint256 amount) internal {
        if (from == address(0)) revert ERC20InvalidSender(address(0));
        if (to == address(0)) revert ERC20InvalidReceiver(address(0));

        AppStorage storage s = LibAppStorage.appStorage();
        uint256 fromBalance = s.erc20Balances[from];
        if (fromBalance < amount) revert ERC20InsufficientBalance(from, fromBalance, amount);

        unchecked {
            s.erc20Balances[from] = fromBalance - amount;
            s.erc20Balances[to] += amount;
        }

        emit ERC20Transfer(from, to, amount);
    }

    function _approve(address owner, address spender, uint256 amount) internal {
        if (owner == address(0)) revert ERC20InvalidApprover(address(0));
        if (spender == address(0)) revert ERC20InvalidSpender(address(0));

        AppStorage storage s = LibAppStorage.appStorage();
        s.erc20Allowances[owner][spender] = amount;

        emit ERC20Approval(owner, spender, amount);
    }

    function _spendAllowance(address owner, address spender, uint256 amount) internal {
        AppStorage storage s = LibAppStorage.appStorage();
        uint256 currentAllowance = s.erc20Allowances[owner][spender];
        if (currentAllowance != type(uint256).max) {
            if (currentAllowance < amount) {
                revert ERC20InsufficientAllowance(spender, currentAllowance, amount);
            }
            unchecked {
                s.erc20Allowances[owner][spender] = currentAllowance - amount;
            }
        }
    }

    function _mint(address to, uint256 amount) internal {
        if (to == address(0)) revert ERC20InvalidReceiver(address(0));

        AppStorage storage s = LibAppStorage.appStorage();
        s.erc20TotalSupply += amount;
        unchecked {
            s.erc20Balances[to] += amount;
        }

        emit ERC20Transfer(address(0), to, amount);
    }

    function _burn(address from, uint256 amount) internal {
        if (from == address(0)) revert ERC20InvalidSender(address(0));

        AppStorage storage s = LibAppStorage.appStorage();
        uint256 balance = s.erc20Balances[from];
        if (balance < amount) revert ERC20InsufficientBalance(from, balance, amount);

        unchecked {
            s.erc20Balances[from] = balance - amount;
            s.erc20TotalSupply -= amount;
        }

        emit ERC20Transfer(from, address(0), amount);
    }
}
