// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "./helpers/DiamondTestBase.sol";

contract MultisigDiamondCutTest is DiamondTestBase {
    address signer1 = address(0x5161);
    address signer2 = address(0x5162);
    address signer3 = address(0x5163);

    MultisigDiamondCutFacet msig;

    function setUp() public override {
        super.setUp();
        _installMultisig();
    }

    function _installMultisig() internal {
        MultisigDiamondCutFacet msigFacet = new MultisigDiamondCutFacet();
        MultisigInit msigInit = new MultisigInit();
        msig = msigFacet;

        FacetCut[] memory cuts = new FacetCut[](2);

        // Remove old diamondCut selector
        bytes4[] memory removeSels = new bytes4[](1);
        removeSels[0] = IDiamondCut.diamondCut.selector;
        cuts[0] = _cut(address(0), FacetCutAction.Remove, removeSels);

        // Add multisig selectors
        cuts[1] = _cut(address(msigFacet), FacetCutAction.Add, _multisigSelectors());

        address[] memory signers = new address[](3);
        signers[0] = signer1;
        signers[1] = signer2;
        signers[2] = signer3;

        IDiamondCut(address(diamond)).diamondCut(
            cuts,
            address(msigInit),
            abi.encodeCall(MultisigInit.init, (signers, 2))
        );
    }

    function testMultisigInstalled() public {
        address[] memory signers = MultisigDiamondCutFacet(address(diamond)).getSigners();
        assertEq(signers.length, 3);
        assertEq(MultisigDiamondCutFacet(address(diamond)).getThreshold(), 2);
    }

    function testOldDiamondCutRemoved() public {
        // The old diamondCut selector should no longer work
        FacetCut[] memory cuts = new FacetCut[](0);
        vm.expectRevert();
        IDiamondCut(address(diamond)).diamondCut(cuts, address(0), "");
    }

    function testProposeCut() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        uint256 proposalId = MultisigDiamondCutFacet(address(diamond)).proposeCut(
            cuts, address(0), ""
        );
        assertEq(proposalId, 1);

        (address proposer, uint256 confirmations,, bool executed) =
            MultisigDiamondCutFacet(address(diamond)).getProposal(1);
        assertEq(proposer, signer1);
        assertEq(confirmations, 1); // Auto-confirmed by proposer
        assertFalse(executed);
    }

    function testConfirmProposal() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");

        vm.prank(signer2);
        MultisigDiamondCutFacet(address(diamond)).confirmProposal(1);

        (, uint256 confirmations,,) =
            MultisigDiamondCutFacet(address(diamond)).getProposal(1);
        assertEq(confirmations, 2);
    }

    function testCannotConfirmTwice() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");

        vm.prank(signer1);
        vm.expectRevert();
        MultisigDiamondCutFacet(address(diamond)).confirmProposal(1);
    }

    function testExecuteProposal() public {
        // Propose an empty diamond cut (no-op, but exercises the flow)
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");

        vm.prank(signer2);
        MultisigDiamondCutFacet(address(diamond)).confirmProposal(1);

        // Now at threshold (2), execute
        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).executeProposal(1);

        (,,, bool executed) = MultisigDiamondCutFacet(address(diamond)).getProposal(1);
        assertTrue(executed);
    }

    function testCannotExecuteBelowThreshold() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");
        // Only 1 confirmation, threshold is 2

        vm.prank(signer1);
        vm.expectRevert();
        MultisigDiamondCutFacet(address(diamond)).executeProposal(1);
    }

    function testNonSignerCannotPropose() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(alice);
        vm.expectRevert();
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");
    }

    function testNonSignerCannotConfirm() public {
        FacetCut[] memory cuts = new FacetCut[](0);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(cuts, address(0), "");

        vm.prank(alice);
        vm.expectRevert();
        MultisigDiamondCutFacet(address(diamond)).confirmProposal(1);
    }

    function testAddSignerViaMultisig() public {
        // Propose a cut that adds alice as signer via init callback
        FacetCut[] memory cuts = new FacetCut[](0);
        bytes memory initCalldata = abi.encodeWithSelector(
            MultisigDiamondCutFacet.addSigner.selector, alice
        );

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).proposeCut(
            cuts, address(diamond), initCalldata
        );

        vm.prank(signer2);
        MultisigDiamondCutFacet(address(diamond)).confirmProposal(1);

        vm.prank(signer1);
        MultisigDiamondCutFacet(address(diamond)).executeProposal(1);

        address[] memory signers = MultisigDiamondCutFacet(address(diamond)).getSigners();
        assertEq(signers.length, 4);
    }

    function testCannotAddSignerDirectly() public {
        // Calling addSigner directly should fail (not executing proposal)
        vm.prank(signer1);
        vm.expectRevert();
        MultisigDiamondCutFacet(address(diamond)).addSigner(alice);
    }
}
