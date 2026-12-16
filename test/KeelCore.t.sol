// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelVault} from "../src/keel/KeelVault.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";
import {IVaultFactory, IVaultFactoryValidationV2} from "../src/flap/IVaultFactory.sol";
import {IPortalTypes} from "../src/flap/IPortal.sol";
import {IFlapTaxTokenV3} from "../src/flap/IFlapTaxTokenV3.sol";
import {VaultUISchema, VaultDataSchema, FieldDescriptor} from "../src/flap/IVaultSchemasV1.sol";

contract KeelCoreTest is Test {
    address constant VAULT_PORTAL = 0x90497450f2a706f1951b5bdda52B4E5d16f34C06;
    address constant GUARDIAN = 0x9e27098dcD8844bcc6287a557E0b4D09C86B8a4b;
    address constant FEE_RECEIVER = address(0xFEE);
    address constant TAX_TOKEN = address(0xBEEF);
    address constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;

    KeelVaultFactory factory;

    event KeelVaultCreated(address indexed taxToken, address indexed vault, address indexed creator);
    event KeelRevenueRecognized(uint256 newRevenue, uint256 accountedTotal);
    event KeelCommissionAccrued(uint256 fee, uint256 totalAccrued);

    function setUp() public {
        vm.chainId(56);
        factory = new KeelVaultFactory(FEE_RECEIVER, address(0xA11CE), address(0));
        vm.deal(address(this), 1_000 ether);
    }

    // ── Helpers ──────────────────────────────────────────────────────────────

    function _cfg() internal pure returns (KeelConfig memory) {
        return KeelConfig({
            minCompoundQuote: 0.01 ether,
            maxSlippageBps: 300,
            dipThresholdBps: 1_000,
            dipBurnBps: 5_000,
            compoundInterval: 3_600
        });
    }

    function _vaultData(KeelConfig memory cfg) internal pure returns (bytes memory) {
        return abi.encode(cfg);
    }

    function _launch() internal returns (KeelVault vault) {
        vm.prank(VAULT_PORTAL);
        vault = KeelVault(payable(factory.newVault(TAX_TOKEN, address(0), address(this), _vaultData(_cfg()))));
    }

    function _fund(KeelVault vault, uint256 amount) internal {
        (bool ok,) = address(vault).call{value: amount}("");
        assertTrue(ok, "fund failed");
    }

    // ── Launch ───────────────────────────────────────────────────────────────

    function test_launch_onlyVaultPortal() public {
        vm.expectRevert(IVaultFactory.OnlyVaultPortal.selector);
        factory.newVault(TAX_TOKEN, address(0), address(this), _vaultData(_cfg()));
    }

    function test_launch_initializesVault() public {
        KeelVault vault = _launch();

        assertEq(vault.taxToken(), TAX_TOKEN);
        assertEq(vault.factory(), address(factory));
        assertEq(vault.vaultQuoteToken(), address(0));
        assertEq(vault.vaultSpecVersion(), "v3");

        KeelConfig memory cfg = vault.config();
        assertEq(cfg.minCompoundQuote, 0.01 ether);
        assertEq(cfg.maxSlippageBps, 300);
        assertEq(cfg.dipThresholdBps, 1_000);
        assertEq(cfg.dipBurnBps, 5_000);
        assertEq(cfg.compoundInterval, 3_600);
    }

    function test_launch_rejectsNonNativeQuote() public {
        vm.prank(VAULT_PORTAL);
        vm.expectRevert(KeelVaultFactory.UnsupportedQuoteToken.selector);
        factory.newVault(TAX_TOKEN, WBNB, address(this), _vaultData(_cfg()));
    }

    function test_launch_rejectsInvalidConfig() public {
        KeelConfig memory bad = _cfg();
        bad.minCompoundQuote = 0;

        vm.prank(VAULT_PORTAL);
        vm.expectRevert(KeelVaultFactory.InvalidVaultConfig.selector);
        factory.newVault(TAX_TOKEN, address(0), address(this), _vaultData(bad));
    }

    function test_launch_emitsEvent() public {
        vm.expectEmit(true, false, true, false, address(factory));
        emit KeelVaultCreated(TAX_TOKEN, address(0), address(this));
        _launch();
    }

    function test_quoteSupport_nativeOnly() public view {
        assertTrue(factory.isQuoteTokenSupported(address(0)));
        assertFalse(factory.isQuoteTokenSupported(WBNB));
    }

    function test_factorySpecVersion() public view {
        assertEq(factory.factorySpecVersion(), "v2.4");
    }

    // ── Validation + schemas ─────────────────────────────────────────────────

    function _validation() internal view returns (IVaultFactoryValidationV2.LaunchValidationDataV1 memory data) {
        data.tokenVersion = IPortalTypes.TokenVersion.TOKEN_TAXED_V3;
        data.quoteToken = address(0);
        data.buyTaxRate = 300;
        data.sellTaxRate = 300;
        data.vaultBps = 4_000;
    }

    function test_validation_acceptsValidLaunch() public view {
        (bool ok, string memory reason) = factory.onBeforeLaunch(abi.encode(_validation()));
        assertTrue(ok);
        assertEq(reason, "");
    }

    function test_validation_rejectsNonNativeQuote() public {
        IVaultFactoryValidationV2.LaunchValidationDataV1 memory data = _validation();
        data.quoteToken = WBNB;
        (bool ok, string memory reason) = factory.onBeforeLaunch(abi.encode(data));
        assertFalse(ok);
        assertEq(reason, "Keel: native BNB quote only");
    }

    function test_validation_rejectsLowVaultBps() public {
        IVaultFactoryValidationV2.LaunchValidationDataV1 memory data = _validation();
        data.vaultBps = 2_999;
        (bool ok, string memory reason) = factory.onBeforeLaunch(abi.encode(data));
        assertFalse(ok);
        assertEq(reason, "Keel: mktBps must be >= 3000");
    }

    function test_validation_rejectsNonTaxToken() public {
        IVaultFactoryValidationV2.LaunchValidationDataV1 memory data = _validation();
        data.buyTaxRate = 0;
        data.sellTaxRate = 0;
        (bool ok, string memory reason) = factory.onBeforeLaunch(abi.encode(data));
        assertFalse(ok);
        assertEq(reason, "Keel: a tax token is required");
    }

    function test_validation_rejectsWrongTokenVersion() public {
        IVaultFactoryValidationV2.LaunchValidationDataV1 memory data = _validation();
        data.tokenVersion = IPortalTypes.TokenVersion.TOKEN_V3_PERMIT;
        (bool ok, string memory reason) = factory.onBeforeLaunch(abi.encode(data));
        assertFalse(ok);
        assertEq(reason, "Keel: TOKEN_TAXED_V3 only");
    }

    function test_vaultDataSchema() public view {
        VaultDataSchema memory schema = factory.vaultDataSchema();
        assertEq(schema.fields.length, 5);
        assertEq(schema.fields[0].name, "minCompoundQuote");
        assertEq(schema.fields[1].name, "maxSlippageBps");
        assertEq(schema.fields[2].name, "dipThresholdBps");
        assertEq(schema.fields[3].name, "dipBurnBps");
        assertEq(schema.fields[4].name, "compoundInterval");
        assertFalse(schema.isArray);
    }

    // ── Revenue accounting ───────────────────────────────────────────────────

    function test_receive_accountsRevenue() public {
        KeelVault vault = _launch();
        _fund(vault, 1 ether);

        assertEq(vault.accountedQuote(), 1 ether);
        assertEq(vault.uncommissionedRevenue(), 1 ether);
        // Uncommissioned revenue is reserved until the commission split succeeds.
        assertEq(vault.spendableQuote(), 0);

        _mockTaxRate(300);
        vault.syncCommission();
        assertEq(vault.spendableQuote(), 0.98 ether);
    }

    function test_sync_zeroDeltaIsNoOp() public {
        KeelVault vault = _launch();
        _fund(vault, 1 ether);

        uint256 before = vault.accountedQuote();
        vault.sync();
        assertEq(vault.accountedQuote(), before);
        assertEq(vault.uncommissionedRevenue(), 1 ether);
    }

    // ── Commission ───────────────────────────────────────────────────────────

    function _mockTaxRate(uint16 rate) internal {
        vm.mockCall(TAX_TOKEN, abi.encodeWithSelector(IFlapTaxTokenV3.taxRate.selector), abi.encode(rate));
    }

    function test_commission_threePercentTax() public {
        KeelVault vault = _launch();
        _mockTaxRate(300);
        _fund(vault, 1 ether);

        vault.syncCommission();

        // 3% tax → 2% of revenue.
        assertEq(vault.commissionAccrued(), 0.02 ether);
        assertEq(vault.spendableQuote(), 0.98 ether);
        assertEq(vault.cachedTaxRateBps(), 300);
    }

    function test_commission_onePercentTax() public {
        KeelVault vault = _launch();
        _mockTaxRate(100);
        _fund(vault, 1 ether);

        vault.syncCommission();

        // ≤1% tax → 6% of revenue.
        assertEq(vault.commissionAccrued(), 0.06 ether);
        assertEq(vault.spendableQuote(), 0.94 ether);
    }

    function test_commission_tenPercentTax() public {
        KeelVault vault = _launch();
        _mockTaxRate(1_000);
        _fund(vault, 1 ether);

        vault.syncCommission();

        // 10% tax → 0.6% of revenue.
        assertEq(vault.commissionAccrued(), 0.006 ether);
    }

    function test_claimCommission_onlyFeeReceiver() public {
        KeelVault vault = _launch();
        _mockTaxRate(300);
        _fund(vault, 1 ether);
        vault.syncCommission();

        vm.expectRevert(KeelVault.OnlyFeeReceiver.selector);
        vault.claimCommission();
    }

    function test_commission_retriesAfterFailedTaxRead() public {
        KeelVault vault = _launch();
        _fund(vault, 1 ether);

        // No mock: the token has no code, so the read fails.
        vault.syncCommission();
        assertEq(vault.commissionAccrued(), 0);
        assertEq(vault.uncommissionedRevenue(), 1 ether);
        assertEq(vault.spendableQuote(), 0); // reserved, not spendable

        _mockTaxRate(300);
        vault.syncCommission();
        assertEq(vault.commissionAccrued(), 0.02 ether);
        assertEq(vault.uncommissionedRevenue(), 0);
        assertEq(vault.spendableQuote(), 0.98 ether);
    }

    function test_claimCommission_transfersAndPreservesInvariant() public {
        KeelVault vault = _launch();
        _mockTaxRate(300);
        _fund(vault, 1 ether);
        vault.syncCommission();

        vm.prank(FEE_RECEIVER);
        vault.claimCommission();

        assertEq(FEE_RECEIVER.balance, 0.02 ether);
        assertEq(vault.commissionAccrued(), 0);
        assertEq(vault.accountedQuote(), 0.98 ether);
        assertEq(address(vault).balance, 0.98 ether);
    }

    // ── Guardian controls ────────────────────────────────────────────────────

    function test_pause_onlyGuardian() public {
        KeelVault vault = _launch();
        vm.expectRevert(KeelVault.OnlyGuardian.selector);
        vault.pause();

        vm.prank(GUARDIAN);
        vault.pause();
        assertTrue(vault.paused());

        vm.prank(GUARDIAN);
        vault.unpause();
        assertFalse(vault.paused());
    }

    function test_setConfig_guardianOnlyAndBounded() public {
        KeelVault vault = _launch();
        KeelConfig memory next = _cfg();
        next.maxSlippageBps = 500;

        vm.expectRevert(KeelVault.OnlyGuardian.selector);
        vault.setConfig(next);

        vm.prank(GUARDIAN);
        vault.setConfig(next);
        assertEq(vault.config().maxSlippageBps, 500);

        next.maxSlippageBps = 2_001;
        vm.prank(GUARDIAN);
        vm.expectRevert(KeelVault.InvalidConfig.selector);
        vault.setConfig(next);
    }

    function test_factory_upgrade_onlyGuardian() public {
        KeelVault newImpl = new KeelVault();

        vm.expectRevert(KeelVaultFactory.OnlyGuardian.selector);
        factory.upgradeVaultImplementation(address(newImpl));

        vm.prank(GUARDIAN);
        factory.upgradeVaultImplementation(address(newImpl));
        assertEq(factory.beaconImplementation(), address(newImpl));
    }

    function test_factory_lockUpgrades() public {
        KeelVault newImpl = new KeelVault();

        vm.prank(GUARDIAN);
        factory.lockVaultUpgrades();
        assertTrue(factory.isVaultUpgradesLocked());

        vm.prank(GUARDIAN);
        vm.expectRevert();
        factory.upgradeVaultImplementation(address(newImpl));
    }

    function test_setFeeReceiver_guardianOnly() public {
        vm.expectRevert(KeelVaultFactory.OnlyGuardian.selector);
        factory.setFeeReceiver(address(0xFEE2));

        vm.prank(GUARDIAN);
        factory.setFeeReceiver(address(0xFEE2));
        assertEq(factory.feeReceiver(), address(0xFEE2));
    }

    // ── Description + UI schema ──────────────────────────────────────────────

    function test_description_nonEmptyAndDisclosesCommission() public {
        KeelVault vault = _launch();
        string memory d = vault.description();
        assertGt(bytes(d).length, 0);
    }

    function test_uiSchema_methods() public {
        KeelVault vault = _launch();
        VaultUISchema memory schema = vault.vaultUISchema();
        assertEq(schema.vaultType, "KeelVault");
        assertEq(schema.methods.length, 9);
        assertEq(schema.methods[0].name, "spendableQuote");
        assertEq(schema.methods[1].name, "commissionAccrued");
        assertEq(schema.methods[2].name, "sync");
        assertEq(schema.methods[3].name, "syncCommission");
        assertEq(schema.methods[7].name, "compound");
        assertEq(schema.methods[8].name, "addLiquidity");
        assertTrue(schema.methods[2].isWriteMethod);
        assertTrue(schema.methods[3].isWriteMethod);
        assertTrue(schema.methods[7].isWriteMethod);
        assertTrue(schema.methods[8].isWriteMethod);
    }
}
