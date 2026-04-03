// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "../libraries/AppStorage.sol";

/// @title MultisigInit
/// @notice Sets initial multisig signers and threshold during diamondCut
contract MultisigInit {
    error InvalidThreshold();
    error NoSigners();

    function init(address[] memory _signers, uint256 _threshold) external {
        if (_signers.length == 0) revert NoSigners();
        if (_threshold == 0 || _threshold > _signers.length) revert InvalidThreshold();

        AppStorage storage s = LibAppStorage.appStorage();

        for (uint256 i = 0; i < _signers.length; i++) {
            s.signers.push(_signers[i]);
            s.isSigner[_signers[i]] = true;
        }
        s.threshold = _threshold;
    }
}
