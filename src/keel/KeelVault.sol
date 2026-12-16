// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {VaultBaseV3} from "../flap/VaultBaseV3.sol";
import {VaultUISchema, VaultMethodSchema, FieldDescriptor, ApproveAction} from "../flap/IVaultSchemasV1.sol";
import {IFlapTaxTokenV3} from "../flap/IFlapTaxTokenV3.sol";
import {KeelConfig} from "./KeelTypes.sol";
import {IKeeVaultFactory} from "./interfaces/IKeeVaultFactory.sol";
import {IERC20} from "@openzeppelin/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/token/ERC20/utils/SafeERC20.sol";
import {Initializable} from "@openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";
import {ReentrancyGuardUpgradeable} from "@openzeppelin-contracts-upgradeable/security/ReentrancyGuardUpgradeable.sol";
import {Strings} from "@openzeppelin/utils/Strings.sol";

/// @title KeelVault
/// @notice Protocol-owned-liquidity vault for a Flap Tax Token V3.
///
/// @dev  ── WHAT IT DOES ────────────────────────────────────────────────────────
/// The vault receives the token's tax revenue (native BNB in v1) and, once the
/// token has graduated to a PancakeSwap V2 pool, converts that revenue into
/// token + quote liquidity that the token permanently owns (LP is burned).
///
/// Phase 1 implements the parts every Keel vault must never get wrong: the V3
/// balance-delta accounting model, the factory commission lien, Guardian
/// controls, and the UI schema. The compounding engine is added in the next
/// commit with its own tests.
///
/// @dev  ── ACCOUNTING MODEL (VaultBaseV3 spec) ────────────────────────────────
///   • `accountedQuote` is the recognized-and-not-yet-spent revenue baseline.
///   • `receive()` recognizes `balance - accountedQuote` and MUST stay light.
///   • Every outflow decrements `accountedQuote` in the same transaction.
///   • `commissionAccrued` is a LIEN inside `accountedQuote`: funds reserved for
///     the factory, not spendable by the engine. `spendableQuote()` is the
///     difference. This keeps the `accountedQuote == balance` invariant intact:
///     claiming commission decrements both the lien and the baseline.
contract KeelVault is Initializable, VaultBaseV3, ReentrancyGuardUpgradeable {
    using SafeERC20 for IERC20;

    // ── Errors ───────────────────────────────────────────────────────────────
    error OnlyGuardian();
    error OnlyFeeReceiver();
    error NothingToClaim();
    error TransferFailed();
    error InvalidConfig();
    error ContractPaused();

    // ── Events ───────────────────────────────────────────────────────────────
    event KeelRevenueRecognized(uint256 newRevenue, uint256 accountedTotal);
    event KeelCommissionAccrued(uint256 fee, uint256 totalAccrued);
    event KeelCommissionClaimed(address indexed receiver, uint256 amount);
    event KeelConfigUpdated(KeelConfig config);
    event KeelPauseChanged(bool paused);

    // ── Immutable-per-vault wiring ───────────────────────────────────────────
    /// @notice The tax token this vault serves (recorded at launch; predicted address).
    address public taxToken;

    /// @notice The Keel factory that deployed this vault.
    address public factory;

    /// @dev Revenue currency: address(0) = native. v1 factories only accept native.
    address internal _quoteToken;

    /// @dev Launch configuration (engine parameters).
    KeelConfig internal _config;

    // ── Accounting ───────────────────────────────────────────────────────────
    /// @notice Recognized-and-not-yet-spent revenue baseline (V3 spec anchor).
    uint256 public accountedQuote;

    /// @notice Revenue recognized but not yet split into commission.
    uint256 public uncommissionedRevenue;

    /// @notice Commission reserved for the factory's fee receiver.
    uint256 public commissionAccrued;

    /// @notice Cached effective tax rate of the token (max of buy/sell), in bps.
    uint16 public cachedTaxRateBps;

    /// @notice Whether `cachedTaxRateBps` has been read successfully at least once.
    bool public taxRateCached;

    /// @notice Guardian pause switch for the compounding engine. Accounting never pauses.
    bool public paused;

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Initialize a freshly deployed BeaconProxy.
    /// @param taxToken_ The (predicted) Flap tax token address.
    /// @param quoteToken_ The launch quote token; address(0) = native.
    /// @param factory_ The Keel factory (supplies `feeReceiver()`).
    /// @param cfg Engine configuration; see {KeelConfig}.
    function initialize(address taxToken_, address quoteToken_, address factory_, KeelConfig calldata cfg)
        external
        initializer
    {
        if (taxToken_ == address(0) || factory_ == address(0)) revert InvalidConfig();
        if (!_validConfig(cfg)) revert InvalidConfig();

        __ReentrancyGuard_init();

        taxToken = taxToken_;
        _quoteToken = quoteToken_;
        factory = factory_;
        _config = cfg;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // V3 spec surface
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc VaultBaseV3
    function vaultQuoteToken() public view override returns (address) {
        return _quoteToken;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Revenue recognition (light: two SSTOREs + one event)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Wake entry point for native revenue and the TaxProcessor's ERC-20 ping.
    receive() external payable {
        _syncRevenue();
    }

    /// @notice Public poke for revenue that arrived without a wake call.
    function sync() external {
        _syncRevenue();
    }

    /// @dev Balance-delta recognition per the V3 spec. A zero-delta wake is a no-op.
    function _syncRevenue() internal {
        uint256 balance = _quoteBalance();
        if (balance <= accountedQuote) return;
        uint256 newRevenue = balance - accountedQuote;
        accountedQuote = balance;
        uncommissionedRevenue += newRevenue;
        emit KeelRevenueRecognized(newRevenue, balance);
    }

    /// @dev Current balance in the vault's revenue currency.
    function _quoteBalance() internal view returns (uint256) {
        address quoteToken = _quoteToken;
        return quoteToken == address(0) ? address(this).balance : IERC20(quoteToken).balanceOf(address(this));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Commission (factory business model, recommended Flap formula)
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Recognize revenue and split the recommended commission.
    /// @dev Permissionless; the engine calls this before spending.
    function syncCommission() external {
        _syncRevenue();
        _settleCommission();
    }

    /// @dev Moves the recommended commission out of spendable revenue into the lien.
    ///      fee = taxRate <= 1% ? revenue * 6/100 : revenue * 6 / taxRateBps.
    function _settleCommission() internal {
        uint256 pending = uncommissionedRevenue;
        if (pending == 0) return;
        uncommissionedRevenue = 0;

        uint16 taxRate = _taxRateBps();
        if (taxRate == 0) return;

        uint256 fee = taxRate <= 100 ? (pending * 600) / 10_000 : (pending * 6) / taxRate;
        if (fee == 0) return;

        commissionAccrued += fee;
        emit KeelCommissionAccrued(fee, commissionAccrued);
    }

    /// @dev Reads and caches the token's effective tax rate. A failed read returns 0
    ///      (no commission) instead of reverting revenue processing.
    function _taxRateBps() internal returns (uint16) {
        if (taxRateCached) return cachedTaxRateBps;
        try IFlapTaxTokenV3(taxToken).taxRate() returns (uint16 rate) {
            cachedTaxRateBps = rate;
            taxRateCached = true;
            return rate;
        } catch {
            return 0;
        }
    }

    /// @notice Claim accrued commission. Only the factory's `feeReceiver()` may call.
    function claimCommission() external nonReentrant {
        if (msg.sender != IKeeVaultFactory(factory).feeReceiver()) revert OnlyFeeReceiver();

        uint256 amount = commissionAccrued;
        if (amount == 0) revert NothingToClaim();

        // Every outflow decrements the baseline in the same transaction.
        commissionAccrued = 0;
        accountedQuote -= amount;

        _payQuote(msg.sender, amount);
        emit KeelCommissionClaimed(msg.sender, amount);
    }

    /// @dev Generic quote payout (native now, ERC-20 when factories support it).
    function _payQuote(address to, uint256 amount) internal {
        if (_quoteToken == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert TransferFailed();
        } else {
            IERC20(_quoteToken).safeTransfer(to, amount);
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The vault's launch configuration.
    function config() external view returns (KeelConfig memory) {
        return _config;
    }

    /// @notice Quote recognized but not reserved for commission (engine-spendable).
    function spendableQuote() public view returns (uint256) {
        return accountedQuote > commissionAccrued ? accountedQuote - commissionAccrued : 0;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Guardian controls
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Pause the compounding engine. Revenue recognition stays live.
    function pause() external {
        if (msg.sender != _getGuardian()) revert OnlyGuardian();
        paused = true;
        emit KeelPauseChanged(true);
    }

    /// @notice Resume the compounding engine.
    function unpause() external {
        if (msg.sender != _getGuardian()) revert OnlyGuardian();
        paused = false;
        emit KeelPauseChanged(false);
    }

    /// @notice Update engine parameters. Guardian-only, bounded.
    function setConfig(KeelConfig calldata newConfig) external {
        if (msg.sender != _getGuardian()) revert OnlyGuardian();
        if (!_validConfig(newConfig)) revert InvalidConfig();
        _config = newConfig;
        emit KeelConfigUpdated(newConfig);
    }

    function _validConfig(KeelConfig memory cfg) internal pure returns (bool) {
        if (cfg.minCompoundQuote == 0) return false;
        if (cfg.maxSlippageBps > 2_000) return false; // ≤ 20%
        if (cfg.dipThresholdBps > 5_000) return false; // ≤ 50%
        if (cfg.dipBurnBps > 10_000) return false; // ≤ 100%
        if (cfg.compoundInterval != 0 && cfg.compoundInterval < 300) return false; // ≥ 5 minutes
        return true;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Description + UI schema
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Human-readable, dynamic vault status. Includes the commission disclosure.
    function description() public view override returns (string memory) {
        return string.concat(
            "Keel POL vault for ",
            Strings.toHexString(uint160(taxToken), 20),
            unicode": recognized ",
            _fmt(accountedQuote),
            unicode" quote, commission ",
            _fmt(commissionAccrued),
            unicode" quote, spendable ",
            _fmt(spendableQuote()),
            unicode". Commission is 6%/3%/2%/0.6% of tax revenue depending on the token tax rate (~0.06% of volume). LP is burned; the vault never holds user deposits."
        );
    }

    /// @dev Formats an 18-decimal value with two decimals for the status banner.
    function _fmt(uint256 value) internal pure returns (string memory) {
        uint256 whole = value / 1e18;
        uint256 cents = (value % 1e18) / 1e16;
        return string.concat(Strings.toString(whole), ".", cents < 10 ? "0" : "", Strings.toString(cents));
    }

    /// @notice On-chain UI schema for Flap's generic vault page.
    function vaultUISchema() public pure override returns (VaultUISchema memory schema) {
        schema.vaultType = "KeelVault";
        schema.description = unicode"Turns a tax token's trading tax into permanent PancakeSwap liquidity it owns. After graduation, keepers compound: buy the token, pair it with quote, burn the LP. / 将交易税转化为永久拥有的 PancakeSwap 流动性。";

        schema.methods = new VaultMethodSchema[](4);

        schema.methods[0].name = "spendableQuote";
        schema.methods[0].description = unicode"Quote available to the compounding engine (excluding commission). / 可用于复投的报价币（不含佣金）。";
        schema.methods[0].inputs = new FieldDescriptor[](0);
        schema.methods[0].outputs = new FieldDescriptor[](1);
        schema.methods[0].outputs[0] = FieldDescriptor("spendable", "uint256", "Spendable quote", 18);
        schema.methods[0].approvals = new ApproveAction[](0);

        schema.methods[1].name = "commissionAccrued";
        schema.methods[1].description = unicode"Commission accrued to the factory fee receiver. / 已计提给工厂手续费接收方的佣金。";
        schema.methods[1].inputs = new FieldDescriptor[](0);
        schema.methods[1].outputs = new FieldDescriptor[](1);
        schema.methods[1].outputs[0] = FieldDescriptor("accrued", "uint256", "Accrued commission", 18);
        schema.methods[1].approvals = new ApproveAction[](0);

        schema.methods[2].name = "sync";
        schema.methods[2].description = unicode"Recognize revenue that arrived without a wake call. / 手动同步未自动识别的收益。";
        schema.methods[2].inputs = new FieldDescriptor[](0);
        schema.methods[2].outputs = new FieldDescriptor[](0);
        schema.methods[2].approvals = new ApproveAction[](0);
        schema.methods[2].isWriteMethod = true;

        schema.methods[3].name = "syncCommission";
        schema.methods[3].description = unicode"Recognize revenue and split the factory commission. / 同步收益并计提工厂佣金。";
        schema.methods[3].inputs = new FieldDescriptor[](0);
        schema.methods[3].outputs = new FieldDescriptor[](0);
        schema.methods[3].approvals = new ApproveAction[](0);
        schema.methods[3].isWriteMethod = true;
    }
}
