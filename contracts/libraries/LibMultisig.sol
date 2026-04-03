// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage} from "./AppStorage.sol";

library LibMultisig {
    error NotSigner();
    error NotExecutingProposal();
    error AlreadyConfirmed();
    error ProposalAlreadyExecuted();
    error ProposalNotReady();
    error InvalidThreshold();
    error SignerAlreadyExists();
    error SignerDoesNotExist();

    function _enforceSigner() internal view {
        AppStorage storage s = LibAppStorage.appStorage();
        if (!s.isSigner[msg.sender]) revert NotSigner();
    }

    function _enforceExecutingProposal() internal view {
        AppStorage storage s = LibAppStorage.appStorage();
        if (!s.multisigExecuting) revert NotExecutingProposal();
    }

    function _isProposalReady(uint256 proposalId) internal view returns (bool) {
        AppStorage storage s = LibAppStorage.appStorage();
        return s.proposals[proposalId].confirmations >= s.threshold
            && !s.proposals[proposalId].executed;
    }
}
