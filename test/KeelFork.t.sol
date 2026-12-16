// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FlapBSCFixture} from "./FlapBSCFixture.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelVault} from "../src/keel/KeelVault.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";
import {IPancakeV2Router02} from "../src/keel/interfaces/IPancakeV2.sol";
import {IPortalLensLike} from "../src/keel/interfaces/IPortalLensLike.sol";
import {IPortalTypes} from "../src/flap/IPortal.sol";
import {IVaultPortalTypes} from "../src/flap/IVaultPortal.sol";

/// @notice Full-path fork test against real BSC contracts:
///         real VaultPortal → real Tax Token V3 (vanity 7777) → KeelVault → real curve buy →
///         real TaxProcessor.dispatch → Keel revenue + commission.
/// @dev Requires BSC_RPC_URL. Run:
///        $env:BSC_RPC_URL="https://bsc-dataseed.binance.org"
///        forge test --match-contract KeelFork -vvv
contract KeelForkTest is FlapBSCFixture {
    address constant KEEL_ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;
    address constant FEE_RECEIVER = address(0xFEE);

    KeelVaultFactory factory;
    KeelVault vault;
    address token;

    function setUp() public {
        if (bytes(vm.envOr("BSC_RPC_URL", string(""))).length == 0) {
            vm.skip(true);
            return;
        }

        _forkBSCMainnet();

        // No-guesswork: verify the router we wire actually is Pancake V2 on this fork.
        assertEq(IPancakeV2Router02(KEEL_ROUTER).WETH(), WBNB, "router/WBNB mismatch");

        factory = new KeelVaultFactory(FEE_RECEIVER, KEEL_ROUTER, FLAP_TRIGGER_SERVICE);

        (bytes32 salt, address predicted) = _findLaunchableSalt();
        IVaultPortalTypes.NewTokenV6WithVaultParams memory params =
            _buildV3TaxTokenParams("Keel Fork Token", "KEEL", salt, address(factory), abi.encode(_cfg()));

        vm.deal(address(this), 100 ether);
        token = vaultPortal.newTokenV6WithVault{value: params.quoteAmt}(params);
        assertEq(token, predicted, "launched token must match the predicted vanity address");

        IVaultPortalTypes.VaultInfo memory info = vaultPortal.getVault(token);
        assertEq(info.vaultFactory, address(factory), "vault factory mismatch");
        vault = KeelVault(payable(info.vault));

        assertEq(vault.taxToken(), token, "tax token mismatch");
        assertEq(vault.vaultQuoteToken(), address(0), "quote token mismatch");
        assertEq(vault.router(), KEEL_ROUTER, "router mismatch");
    }

    function _cfg() internal pure returns (KeelConfig memory) {
        return KeelConfig({
            minCompoundQuote: 0.01 ether,
            maxSlippageBps: 300,
            dipThresholdBps: 1_000,
            dipBurnBps: 5_000,
            compoundInterval: 3_600
        });
    }

    /// @dev Finds a 7777 salt that is neither salt-locked nor already staged on the fork.
    function _findLaunchableSalt() internal returns (bytes32 salt, address predicted) {
        for (uint256 i = 0; i < 10; i++) {
            salt = _findVanitySalt(VanityType.VANITY_7777, TOKEN_IMPL_TAXED_V3, PORTAL);
            predicted = _predictAddress(TOKEN_IMPL_TAXED_V3, salt, PORTAL);

            IPortalTypes.SaltLockEntry memory lock = portal.getSaltLock(salt);
            (bool known, uint8 status) = _tokenStatus(predicted);

            // Unknown (revert = TokenNotFound) or explicitly Invalid both mean available.
            if (lock.locker == address(0) && (!known || status == 0)) return (salt, predicted);
        }
        revert("KeelFork: no launchable salt");
    }

    /// @dev `getTokenV8Safe` reverts with TokenNotFound for unknown tokens; treat that as absent.
    function _tokenStatus(address token_) internal view returns (bool known, uint8 status) {
        (bool ok, bytes memory data) =
            PORTAL.staticcall(abi.encodeWithSelector(IPortalLensLike.getTokenV8Safe.selector, token_));
        if (!ok || data.length < 32) return (false, 0);
        return (true, abi.decode(data, (uint8)));
    }

    function test_fork_launchAcceptedByRealVaultPortal() public view {
        // setUp already launched; this documents the key integration guarantee.
        IVaultPortalTypes.VaultInfo memory info = vaultPortal.getVault(token);
        assertEq(info.vault, address(vault));
        assertEq(info.vaultFactory, address(factory));
        assertEq(vault.factory(), address(factory));
    }

    function test_fork_curveBuyDispatchesTaxToVault() public {
        _buyOnBC(token, 1 ether);

        uint256 pending = _pendingMarketBalance(token);
        assertGt(pending, 0, "pre-bond tax must accrue before dispatch");

        _dispatchTax(token);

        assertGt(vault.accountedQuote(), 0, "vault recognized revenue");
        assertEq(vault.uncommissionedRevenue(), vault.accountedQuote(), "all revenue pending commission");

        vault.syncCommission();

        assertGt(vault.cachedTaxRateBps(), 0, "real tax rate read");
        assertGt(vault.commissionAccrued(), 0, "commission split");
        assertLe(vault.commissionAccrued(), vault.accountedQuote(), "lien invariant");
    }

    function test_fork_vaultPauseGuardianOnly() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(KeelVault.OnlyGuardian.selector);
        vault.pause();
    }
}
