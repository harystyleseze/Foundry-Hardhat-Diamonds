// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {AppStorage, LibAppStorage, Proposal} from "../libraries/AppStorage.sol";
import {LibDiamond} from "../libraries/LibDiamond.sol";
import {LibMultisig} from "../libraries/LibMultisig.sol";
import {IDiamondCut} from "../interfaces/IDiamondCut.sol";

/// @title MultisigDiamondCutFacet
/// @notice N-of-M multisig-controlled diamond cuts -- replaces owner-only DiamondCutFacet
contract MultisigDiamondCutFacet {
    event ProposalCreated(uint256 indexed proposalId, address indexed proposer);
    event ProposalConfirmed(uint256 indexed proposalId, address indexed signer);
    event ProposalExecuted(uint256 indexed proposalId);
    event SignerAdded(address indexed signer);
    event SignerRemoved(address indexed signer);
    event ThresholdChanged(uint256 newThreshold);

    function proposeCut(
        IDiamondCut.FacetCut[] calldata _diamondCut,
        address _init,
        bytes calldata _calldata
    ) external returns (uint256 proposalId) {
        LibMultisig._enforceSigner();
        AppStorage storage s = LibAppStorage.appStorage();

        s.proposalCount += 1;
        proposalId = s.proposalCount;

        Proposal storage p = s.proposals[proposalId];
        p.proposer = msg.sender;
        p.encodedCut = abi.encode(_diamondCut, _init, _calldata);
        p.createdAt = block.timestamp;
        p.confirmations = 1;

        s.proposalConfirmations[proposalId][msg.sender] = true;

        emit ProposalCreated(proposalId, msg.sender);
        emit ProposalConfirmed(proposalId, msg.sender);
    }

    function confirmProposal(uint256 proposalId) external {
        LibMultisig._enforceSigner();
        AppStorage storage s = LibAppStorage.appStorage();

        if (s.proposals[proposalId].executed) revert LibMultisig.ProposalAlreadyExecuted();
        if (s.proposalConfirmations[proposalId][msg.sender]) revert LibMultisig.AlreadyConfirmed();

        s.proposalConfirmations[proposalId][msg.sender] = true;
        s.proposals[proposalId].confirmations += 1;

        emit ProposalConfirmed(proposalId, msg.sender);
    }

    function executeProposal(uint256 proposalId) external {
        LibMultisig._enforceSigner();
        AppStorage storage s = LibAppStorage.appStorage();

        if (!LibMultisig._isProposalReady(proposalId)) revert LibMultisig.ProposalNotReady();

        Proposal storage p = s.proposals[proposalId];
        p.executed = true;

        (
            IDiamondCut.FacetCut[] memory cuts,
            address init,
            bytes memory callData
        ) = abi.decode(p.encodedCut, (IDiamondCut.FacetCut[], address, bytes));

        s.multisigExecuting = true;
        LibDiamond.diamondCut(cuts, init, callData);
        s.multisigExecuting = false;

        emit ProposalExecuted(proposalId);
    }

    function addSigner(address signer) external {
        LibMultisig._enforceExecutingProposal();
        AppStorage storage s = LibAppStorage.appStorage();
        if (s.isSigner[signer]) revert LibMultisig.SignerAlreadyExists();

        s.signers.push(signer);
        s.isSigner[signer] = true;

        emit SignerAdded(signer);
    }

    function removeSigner(address signer) external {
        LibMultisig._enforceExecutingProposal();
        AppStorage storage s = LibAppStorage.appStorage();
        if (!s.isSigner[signer]) revert LibMultisig.SignerDoesNotExist();

        s.isSigner[signer] = false;

        // Remove from array (swap and pop)
        for (uint256 i = 0; i < s.signers.length; i++) {
            if (s.signers[i] == signer) {
                s.signers[i] = s.signers[s.signers.length - 1];
                s.signers.pop();
                break;
            }
        }

        if (s.threshold > s.signers.length) {
            s.threshold = s.signers.length;
        }

        emit SignerRemoved(signer);
    }

    function setThreshold(uint256 _threshold) external {
        LibMultisig._enforceExecutingProposal();
        AppStorage storage s = LibAppStorage.appStorage();
        if (_threshold == 0 || _threshold > s.signers.length) {
            revert LibMultisig.InvalidThreshold();
        }
        s.threshold = _threshold;
        emit ThresholdChanged(_threshold);
    }

    function getProposal(uint256 proposalId) external view returns (
        address proposer,
        uint256 confirmations,
        uint256 createdAt,
        bool executed
    ) {
        AppStorage storage s = LibAppStorage.appStorage();
        Proposal storage p = s.proposals[proposalId];
        return (p.proposer, p.confirmations, p.createdAt, p.executed);
    }

    function getSigners() external view returns (address[] memory) {
        return LibAppStorage.appStorage().signers;
    }

    function getThreshold() external view returns (uint256) {
        return LibAppStorage.appStorage().threshold;
    }
}
