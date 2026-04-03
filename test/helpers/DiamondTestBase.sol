// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.0;

import "forge-std/Test.sol";
import "../../contracts/Diamond.sol";
import "../../contracts/interfaces/IDiamondCut.sol";
import "../../contracts/interfaces/IDiamondLoupe.sol";
import "../../contracts/interfaces/IERC165.sol";
import "../../contracts/interfaces/IERC721.sol";
import "../../contracts/interfaces/IERC721Metadata.sol";
import "../../contracts/interfaces/IERC721Enumerable.sol";
import "../../contracts/facets/DiamondCutFacet.sol";
import "../../contracts/facets/DiamondLoupeFacet.sol";
import "../../contracts/facets/OwnershipFacet.sol";
import "../../contracts/facets/ERC721Facet.sol";
import "../../contracts/facets/ERC721MetadataFacet.sol";
import "../../contracts/facets/ERC721EnumerableFacet.sol";
import "../../contracts/facets/ERC721MintFacetV3.sol";
import "../../contracts/facets/ERC20Facet.sol";
import "../../contracts/facets/StakingFacet.sol";
import "../../contracts/facets/MarketplaceFacet.sol";
import "../../contracts/facets/BorrowerFacet.sol";
import "../../contracts/facets/SVGFacet.sol";
import "../../contracts/facets/MultisigDiamondCutFacet.sol";
import "../../contracts/upgradeInitializers/FullUpgradeInit.sol";
import "../../contracts/upgradeInitializers/MultisigInit.sol";

/// @notice Shared test base that deploys the full Diamond with all facets
abstract contract DiamondTestBase is Test, IDiamondCut {
    Diamond diamond;
    address owner;
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address charlie = address(0xC4A411E);

    // Deployed facet addresses (for Loupe checks)
    ERC721MintFacetV3 mintFacet;
    ERC20Facet erc20Facet;
    StakingFacet stakingFacet;
    MarketplaceFacet marketplaceFacet;
    BorrowerFacet borrowerFacet;
    SVGFacet svgFacet;

    uint256 constant INITIAL_ERC20_SUPPLY = 1_000_000 ether;
    uint256 constant REWARD_RATE = 1 ether; // 1 token per second per staked NFT

    function setUp() public virtual {
        owner = address(this);
        _deployFullDiamond();
    }

    function _deployFullDiamond() internal {
        // Core
        DiamondCutFacet dCut = new DiamondCutFacet();
        diamond = new Diamond(owner, address(dCut));

        DiamondLoupeFacet dLoupe = new DiamondLoupeFacet();
        OwnershipFacet ownerF = new OwnershipFacet();
        ERC721Facet erc721F = new ERC721Facet();
        ERC721MetadataFacet metaF = new ERC721MetadataFacet();
        ERC721EnumerableFacet enumF = new ERC721EnumerableFacet();
        mintFacet = new ERC721MintFacetV3();
        erc20Facet = new ERC20Facet();
        stakingFacet = new StakingFacet();
        marketplaceFacet = new MarketplaceFacet();
        borrowerFacet = new BorrowerFacet();
        svgFacet = new SVGFacet();
        FullUpgradeInit fullInit = new FullUpgradeInit();

        FacetCut[] memory cuts = new FacetCut[](11);
        uint256 i = 0;

        cuts[i++] = _cut(address(dLoupe), FacetCutAction.Add, _loupeSelectors());
        cuts[i++] = _cut(address(ownerF), FacetCutAction.Add, _ownerSelectors());
        cuts[i++] = _cut(address(erc721F), FacetCutAction.Add, _erc721Selectors());
        cuts[i++] = _cut(address(metaF), FacetCutAction.Add, _metadataSelectors());
        cuts[i++] = _cut(address(enumF), FacetCutAction.Add, _enumerableSelectors());
        cuts[i++] = _cut(address(mintFacet), FacetCutAction.Add, _mintV3Selectors());
        cuts[i++] = _cut(address(erc20Facet), FacetCutAction.Add, _erc20Selectors());
        cuts[i++] = _cut(address(stakingFacet), FacetCutAction.Add, _stakingSelectors());
        cuts[i++] = _cut(address(marketplaceFacet), FacetCutAction.Add, _marketplaceSelectors());
        cuts[i++] = _cut(address(borrowerFacet), FacetCutAction.Add, _borrowerSelectors());
        cuts[i++] = _cut(address(svgFacet), FacetCutAction.Add, _svgSelectors());

        IDiamondCut(address(diamond)).diamondCut(
            cuts,
            address(fullInit),
            abi.encodeCall(FullUpgradeInit.init, (
                "DiamondNFT", "DNFT", 10000,
                "DiamondCoin", "DCOIN", INITIAL_ERC20_SUPPLY, owner,
                REWARD_RATE
            ))
        );
    }

    // ============ Mint helpers ============

    function _mintNFT(address to) internal returns (uint256) {
        return ERC721MintFacetV3(address(diamond)).mint(to);
    }

    function _giveERC20(address to, uint256 amount) internal {
        ERC20Facet(address(diamond)).erc20Transfer(to, amount);
    }

    // ============ IDiamondCut stub ============

    function diamondCut(FacetCut[] calldata, address, bytes calldata) external override {}

    // ============ FacetCut builder ============

    function _cut(address facet, FacetCutAction action, bytes4[] memory sels)
        internal pure returns (FacetCut memory)
    {
        return FacetCut({facetAddress: facet, action: action, functionSelectors: sels});
    }

    // ============ Selector arrays ============

    function _loupeSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](5);
        s[0] = IDiamondLoupe.facetAddress.selector;
        s[1] = IDiamondLoupe.facetAddresses.selector;
        s[2] = IDiamondLoupe.facetFunctionSelectors.selector;
        s[3] = IDiamondLoupe.facets.selector;
        s[4] = IERC165.supportsInterface.selector;
    }

    function _ownerSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](2);
        s[0] = OwnershipFacet.owner.selector;
        s[1] = OwnershipFacet.transferOwnership.selector;
    }

    function _erc721Selectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](9);
        s[0] = IERC721.balanceOf.selector;
        s[1] = IERC721.ownerOf.selector;
        s[2] = bytes4(keccak256("safeTransferFrom(address,address,uint256,bytes)"));
        s[3] = bytes4(keccak256("safeTransferFrom(address,address,uint256)"));
        s[4] = IERC721.transferFrom.selector;
        s[5] = IERC721.approve.selector;
        s[6] = IERC721.setApprovalForAll.selector;
        s[7] = IERC721.getApproved.selector;
        s[8] = IERC721.isApprovedForAll.selector;
    }

    function _metadataSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](3);
        s[0] = IERC721Metadata.name.selector;
        s[1] = IERC721Metadata.symbol.selector;
        s[2] = ERC721MetadataFacet.setBaseURI.selector;
    }

    function _enumerableSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](3);
        s[0] = IERC721Enumerable.totalSupply.selector;
        s[1] = IERC721Enumerable.tokenByIndex.selector;
        s[2] = IERC721Enumerable.tokenOfOwnerByIndex.selector;
    }

    function _mintV3Selectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](5);
        s[0] = bytes4(keccak256("mint(address)"));
        s[1] = bytes4(keccak256("safeMint(address)"));
        s[2] = bytes4(keccak256("safeMint(address,bytes)"));
        s[3] = ERC721MintFacetV3.mintWithId.selector;
        s[4] = ERC721MintFacetV3.burn.selector;
    }

    function _erc20Selectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](9);
        s[0] = ERC20Facet.erc20Name.selector;
        s[1] = ERC20Facet.erc20Symbol.selector;
        s[2] = ERC20Facet.erc20Decimals.selector;
        s[3] = ERC20Facet.erc20TotalSupply.selector;
        s[4] = ERC20Facet.erc20BalanceOf.selector;
        s[5] = ERC20Facet.erc20Transfer.selector;
        s[6] = ERC20Facet.erc20Approve.selector;
        s[7] = ERC20Facet.erc20Allowance.selector;
        s[8] = ERC20Facet.erc20TransferFrom.selector;
    }

    function _stakingSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](5);
        s[0] = StakingFacet.stake.selector;
        s[1] = StakingFacet.unstake.selector;
        s[2] = StakingFacet.claimRewards.selector;
        s[3] = StakingFacet.calculateRewards.selector;
        s[4] = StakingFacet.getStakeInfo.selector;
    }

    function _marketplaceSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](4);
        s[0] = MarketplaceFacet.listForSale.selector;
        s[1] = MarketplaceFacet.cancelListing.selector;
        s[2] = MarketplaceFacet.buyNFT.selector;
        s[3] = MarketplaceFacet.getListingInfo.selector;
    }

    function _borrowerSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](5);
        s[0] = BorrowerFacet.listForBorrow.selector;
        s[1] = BorrowerFacet.borrowNFT.selector;
        s[2] = BorrowerFacet.returnNFT.selector;
        s[3] = BorrowerFacet.liquidateBorrow.selector;
        s[4] = BorrowerFacet.getBorrowInfo.selector;
    }

    function _svgSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](1);
        s[0] = SVGFacet.tokenURI.selector;
    }

    function _multisigSelectors() internal pure returns (bytes4[] memory s) {
        s = new bytes4[](9);
        s[0] = MultisigDiamondCutFacet.proposeCut.selector;
        s[1] = MultisigDiamondCutFacet.confirmProposal.selector;
        s[2] = MultisigDiamondCutFacet.executeProposal.selector;
        s[3] = MultisigDiamondCutFacet.addSigner.selector;
        s[4] = MultisigDiamondCutFacet.removeSigner.selector;
        s[5] = MultisigDiamondCutFacet.setThreshold.selector;
        s[6] = MultisigDiamondCutFacet.getProposal.selector;
        s[7] = MultisigDiamondCutFacet.getSigners.selector;
        s[8] = MultisigDiamondCutFacet.getThreshold.selector;
    }
}
