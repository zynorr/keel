// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {VaultBaseV3} from "../flap/VaultBaseV3.sol";
import {VaultUISchema, VaultMethodSchema, FieldDescriptor, ApproveAction} from "../flap/IVaultSchemasV1.sol";
import {IFlapTaxTokenV3} from "../flap/IFlapTaxTokenV3.sol";
import {IPortalTypes} from "../flap/IPortal.sol";
import {IFlapTriggerService, ITriggerReceiver} from "../flap/IFlapTriggerService.sol";
import {KeelConfig} from "./KeelTypes.sol";
import {IKeeVaultFactory} from "./interfaces/IKeeVaultFactory.sol";
import {IPancakeV2Router02, IPancakeV2Pair} from "./interfaces/IPancakeV2.sol";
import {IPortalLensLike} from "./interfaces/IPortalLensLike.sol";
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
contract KeelVault is Initializable, VaultBaseV3, ReentrancyGuardUpgradeable, ITriggerReceiver {
    using SafeERC20 for IERC20;

    // ── Errors ───────────────────────────────────────────────────────────────
    error OnlyGuardian();
    error OnlyFeeReceiver();
    error NothingToClaim();
    error TransferFailed();
    error InvalidConfig();
    error ContractPaused();
    error NotMigrated();
    error BelowMinCompound();
    error NothingPending();
    error BadPool();
    error SwapFailed();
    error LiquidityFailed();
    error NotConfigured();
    error OnlyTriggerService();
    error OnlySelf();

    // ── Events ───────────────────────────────────────────────────────────────
    event KeelRevenueRecognized(uint256 newRevenue, uint256 accountedTotal);
    event KeelCommissionAccrued(uint256 fee, uint256 totalAccrued);
    event KeelCommissionClaimed(address indexed receiver, uint256 amount);
    event KeelConfigUpdated(KeelConfig config);
    event KeelPauseChanged(bool paused);
    event KeelCompounded(uint256 quoteSpent, uint256 tokensReceived, uint256 tokensBurned);
    event KeelLpAdded(uint256 tokensUsed, uint256 quoteUsed, uint256 liquidityBurned);
    event KeelTriggerArmed(uint256 indexed requestId, uint64 executeAfter, uint256 fee);
    event KeelTriggerExecuted(uint256 indexed requestId, bool compounded, uint256 nextRequestId);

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

    // ── External wiring (set once at initialization) ─────────────────────────
    /// @notice PancakeSwap V2 router used for buys and liquidity adds.
    address public router;

    /// @notice Flap Trigger Service (address(0) = automation disabled).
    address public triggerService;

    // ── Engine state (appended after the accounting layout) ───────────────────
    /// @notice Tokens bought by `compound()` and awaiting pairing in `addLiquidity()`.
    uint256 public pendingToken;

    /// @notice Cumulative quote spent on buys.
    uint256 public cumulativeQuoteSpent;

    /// @notice Cumulative tokens received from buys (before burns).
    uint256 public cumulativeTokenBought;

    /// @notice Cumulative quote paired into PancakeSwap liquidity.
    uint256 public quoteToLp;

    /// @notice Cumulative LP units burned (sent to the dead address by the router).
    uint256 public lpBurned;

    /// @notice Timestamp of the last successful compound.
    uint256 public lastCompound;

    /// @dev LP is sent here by the router; it is permanently unrecoverable.
    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;

    /// @dev Router deadline cushion for buys and liquidity adds.
    uint256 public constant SWAP_DEADLINE = 300;

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// @notice Initialize a freshly deployed BeaconProxy.
    /// @param taxToken_ The (predicted) Flap tax token address.
    /// @param quoteToken_ The launch quote token; address(0) = native.
    /// @param factory_ The Keel factory (supplies `feeReceiver()`).
    /// @param cfg Engine configuration; see {KeelConfig}.
    function initialize(
        address taxToken_,
        address quoteToken_,
        address factory_,
        address router_,
        address triggerService_,
        KeelConfig calldata cfg
    ) external initializer {
        if (taxToken_ == address(0) || factory_ == address(0) || router_ == address(0)) {
            revert InvalidConfig();
        }
        if (!_validConfig(cfg)) revert InvalidConfig();

        __ReentrancyGuard_init();

        taxToken = taxToken_;
        _quoteToken = quoteToken_;
        factory = factory_;
        router = router_;
        triggerService = triggerService_;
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

        uint16 taxRate = _taxRateBps();
        if (taxRate == 0) return; // keep pending: retry after a successful tax-rate read
        uncommissionedRevenue = 0;

        uint256 fee = taxRate <= 100 ? (pending * 600) / 10_000 : (pending * 6) / taxRate;
        if (fee == 0) return;

        commissionAccrued += fee;
        emit KeelCommissionAccrued(fee, commissionAccrued);
    }

    /// @dev Reads and caches the token's effective tax rate. A failed read returns 0
    ///      (no commission) instead of reverting revenue processing.
    function _taxRateBps() internal returns (uint16) {
        if (taxRateCached) return cachedTaxRateBps;

        (bool ok, bytes memory data) = taxToken.staticcall(abi.encodeCall(IFlapTaxTokenV3.taxRate, ()));
        if (!ok || data.length < 32) return 0;

        uint256 raw = abi.decode(data, (uint256));
        if (raw == 0 || raw > type(uint16).max) return 0;

        cachedTaxRateBps = uint16(raw);
        taxRateCached = true;
        return cachedTaxRateBps;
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
    // Compounding engine
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Buy the token with spendable quote. Permissionless; graduation required.
    /// @dev Revenue is recognized and commission split first, so the keeper always
    ///      operates on the same numbers the UI shows.
    function compound() external nonReentrant {
        _syncRevenue();
        _settleCommission();
        _compoundInternal();
    }

    /// @dev Core buy logic. The token must be DEX-listed (status 4) and the pool known.
    function _compoundInternal() internal {
        if (paused) revert ContractPaused();

        (uint8 status, address pool) = _tokenState();
        if (status != 4 || pool == address(0)) revert NotMigrated();

        uint256 quote = spendableQuote();
        if (quote < _config.minCompoundQuote) revert BelowMinCompound();

        // Reserve the next trigger fee so automation can re-arm after this buy.
        uint256 feeReserve = _triggerFee();
        if (quote < feeReserve) revert BelowMinCompound();
        quote -= feeReserve;
        if (quote < _config.minCompoundQuote) revert BelowMinCompound();

        address token = taxToken;
        address weth = IPancakeV2Router02(router).WETH();

        address[] memory path = new address[](2);
        path[0] = weth;
        path[1] = token;

        uint256[] memory amounts = IPancakeV2Router02(router).getAmountsOut(quote, path);
        if (amounts.length != 2 || amounts[1] == 0) revert SwapFailed();

        uint256 minOut = (amounts[1] * (10_000 - _config.maxSlippageBps)) / 10_000;

        // Average cost BEFORE this buy decides whether this is a dip.
        uint256 avg = _averageCost();
        uint256 spotPrice = _price(pool);

        uint256 beforeBalance = IERC20(token).balanceOf(address(this));
        IPancakeV2Router02(router).swapExactETHForTokensSupportingFeeOnTransferTokens{value: quote}(
            minOut, path, address(this), block.timestamp + SWAP_DEADLINE
        );
        uint256 received = IERC20(token).balanceOf(address(this)) - beforeBalance;
        if (received == 0) revert SwapFailed();

        // Every outflow decrements the baseline in the same transaction.
        accountedQuote -= quote;
        cumulativeQuoteSpent += quote;
        cumulativeTokenBought += received;
        lastCompound = block.timestamp;

        uint256 burnAmount;
        if (avg > 0 && spotPrice > 0 && spotPrice * 10_000 < avg * (10_000 - _config.dipThresholdBps)) {
            burnAmount = (received * _config.dipBurnBps) / 10_000;
        }

        if (burnAmount > 0) {
            pendingToken += received - burnAmount;
            IERC20(token).safeTransfer(DEAD, burnAmount);
        } else {
            pendingToken += received;
        }

        emit KeelCompounded(quote, received, burnAmount);
    }

    /// @notice Pair pending tokens with spendable quote into the PancakeSwap pool and burn the LP.
    /// @dev Permissionless. Uses the current reserve ratio, so it can be called by anyone after
    ///      a compound without giving the caller any advantage.
    function addLiquidity() external nonReentrant {
        _syncRevenue();
        _settleCommission();
        if (paused) revert ContractPaused();

        uint256 tokens = pendingToken;
        if (tokens == 0) revert NothingPending();

        (uint8 status, address pool) = _tokenState();
        if (status != 4 || pool == address(0)) revert NotMigrated();

        uint256 quote = spendableQuote();
        if (quote == 0) revert BelowMinCompound();

        (uint256 tokenAmount, uint256 quoteAmount) = _quoteForLiquidity(pool, tokens, quote);
        if (tokenAmount == 0 || quoteAmount == 0) revert LiquidityFailed();

        (uint256 usedToken, uint256 actualQuoteSpent, uint256 liquidity) =
            _addLiquidityToRouter(taxToken, tokenAmount, quoteAmount);
        if (usedToken == 0 || liquidity == 0 || actualQuoteSpent == 0) revert LiquidityFailed();

        pendingToken = tokens - usedToken;
        accountedQuote -= actualQuoteSpent;
        quoteToLp += actualQuoteSpent;
        lpBurned += liquidity;

        emit KeelLpAdded(usedToken, actualQuoteSpent, liquidity);
    }

    /// @dev Chooses the token/quote amounts that match the pool's current reserve ratio.
    function _quoteForLiquidity(address pool, uint256 tokens, uint256 quote)
        internal
        view
        returns (uint256 tokenAmount, uint256 quoteAmount)
    {
        (uint256 tokenReserve, uint256 quoteReserve) = _reserves(pool);
        if (tokenReserve == 0 || quoteReserve == 0) revert BadPool();

        uint256 desiredQuote = (tokens * quoteReserve) / tokenReserve;
        if (quote >= desiredQuote) {
            return (tokens, desiredQuote);
        }
        return ((quote * tokenReserve) / quoteReserve, quote);
    }

    /// @dev Approves, adds liquidity, resets the approval, and measures the actual quote spent.
    function _addLiquidityToRouter(address token, uint256 tokenAmount, uint256 quoteAmount)
        internal
        returns (uint256 usedToken, uint256 quoteSpent, uint256 liquidity)
    {
        uint256 minToken = (tokenAmount * (10_000 - _config.maxSlippageBps)) / 10_000;
        uint256 minQuote = (quoteAmount * (10_000 - _config.maxSlippageBps)) / 10_000;

        IERC20(token).forceApprove(router, tokenAmount);

        uint256 balanceBefore = address(this).balance;
        (usedToken,, liquidity) = IPancakeV2Router02(router).addLiquidityETH{value: quoteAmount}(
            token, tokenAmount, minToken, minQuote, DEAD, block.timestamp + SWAP_DEADLINE
        );
        uint256 balanceAfter = address(this).balance;

        IERC20(token).forceApprove(router, 0);

        quoteSpent = balanceBefore > balanceAfter ? balanceBefore - balanceAfter : 0;
    }

    // ── Engine views ─────────────────────────────────────────────────────────

    /// @notice Average quote paid per token across all compounds (1e18 fixed point).
    function averageCost() public view returns (uint256) {
        return _averageCost();
    }

    /// @notice Current pool price in quote per token (1e18 fixed point). 0 when not migrated.
    function price() public view returns (uint256) {
        (, address pool) = _tokenState();
        if (pool == address(0)) return 0;
        return _price(pool);
    }

    /// @notice Quote spent on liquidity + quote locked in pending tokens at the current price.
    function polValueQuote() public view returns (uint256) {
        uint256 pending = pendingToken;
        if (pending == 0) return quoteToLp;
        uint256 p = price();
        return quoteToLp + (p == 0 ? 0 : (pending * p) / 1e18);
    }

    // ── Internal helpers ─────────────────────────────────────────────────────

    function _averageCost() internal view returns (uint256) {
        uint256 bought = cumulativeTokenBought;
        return bought == 0 ? 0 : (cumulativeQuoteSpent * 1e18) / bought;
    }

    function _tokenState() internal view returns (uint8 status, address pool) {
        IPortalTypes.TokenStateV8Safe memory state = IPortalLensLike(_getPortal()).getTokenV8Safe(taxToken);
        return (state.status, state.pool);
    }

    function _price(address pool) internal view returns (uint256) {
        (uint256 tokenReserve, uint256 quoteReserve) = _reserves(pool);
        if (tokenReserve == 0) return 0;
        return (quoteReserve * 1e18) / tokenReserve;
    }

    function _reserves(address pool) internal view returns (uint256 tokenReserve, uint256 quoteReserve) {
        IPancakeV2Pair pair = IPancakeV2Pair(pool);
        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        if (pair.token0() == taxToken) {
            return (uint256(reserve0), uint256(reserve1));
        }
        return (uint256(reserve1), uint256(reserve0));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Trigger Service automation
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Schedule a compound through Flap's Trigger Service. Permissionless; the fee is an
    ///         outflow, so the recognized baseline shrinks in the same transaction.
    function armTrigger(uint64 executeAfter) external {
        if (triggerService == address(0)) revert NotConfigured();
        _syncRevenue();
        _settleCommission();

        uint256 fee = IFlapTriggerService(triggerService).getFee();
        if (spendableQuote() < fee) revert BelowMinCompound();

        uint256 requestId = IFlapTriggerService(triggerService).requestTrigger{value: fee}(executeAfter);
        accountedQuote -= fee;
        emit KeelTriggerArmed(requestId, executeAfter, fee);
    }

    /// @inheritdoc ITriggerReceiver
    /// @dev Best effort: a failing compound must not burn the trigger, and the vault only re-arms
    ///      when the interval is configured and the fee is affordable.
    function trigger(uint256 requestId) external override {
        if (msg.sender != triggerService) revert OnlyTriggerService();

        bool compounded;
        if (!paused) {
            try this.compoundFromTrigger() {
                compounded = true;
            } catch {}
        }

        uint256 nextRequestId;
        if (!paused && _config.compoundInterval > 0) {
            nextRequestId = _tryArmNext(uint64(block.timestamp + _config.compoundInterval));
        }

        emit KeelTriggerExecuted(requestId, compounded, nextRequestId);
    }

    /// @notice Self-call target used by `trigger` so a failing compound can be caught.
    function compoundFromTrigger() external nonReentrant {
        if (msg.sender != address(this)) revert OnlySelf();
        _syncRevenue();
        _settleCommission();
        _compoundInternal();
    }

    /// @dev Schedules the next trigger if the fee is affordable. Never reverts the caller.
    function _tryArmNext(uint64 executeAfter) internal returns (uint256 requestId) {
        uint256 fee = IFlapTriggerService(triggerService).getFee();
        if (spendableQuote() < fee) return 0;

        try IFlapTriggerService(triggerService).requestTrigger{value: fee}(executeAfter) returns (uint256 id) {
            accountedQuote -= fee;
            emit KeelTriggerArmed(id, executeAfter, fee);
            return id;
        } catch {
            return 0;
        }
    }

    /// @dev Fee required by the Trigger Service, or 0 when automation is disabled/unreadable.
    function _triggerFee() internal view returns (uint256) {
        if (triggerService == address(0) || _config.compoundInterval == 0) return 0;

        (bool ok, bytes memory data) = triggerService.staticcall(abi.encodeCall(IFlapTriggerService.getFee, ()));
        if (!ok || data.length < 32) return 0;
        return abi.decode(data, (uint256));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Views
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice The vault's launch configuration.
    function config() external view returns (KeelConfig memory) {
        return _config;
    }

    /// @notice Quote recognized but not yet spendable by the engine.
    /// @dev Reserves both the accrued commission AND revenue whose commission has not been
    ///      split yet. If the tax-rate read fails, that revenue stays untouched until a later
    ///      settlement succeeds — the vault can never spend money that still owes commission.
    function spendableQuote() public view returns (uint256) {
        uint256 reserved = commissionAccrued + uncommissionedRevenue;
        return accountedQuote > reserved ? accountedQuote - reserved : 0;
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
        schema.description =
            unicode"Turns a tax token's trading tax into permanent PancakeSwap liquidity it owns. After graduation, keepers compound: buy the token, pair it with quote, burn the LP. / 将交易税转化为永久拥有的 PancakeSwap 流动性。";

        schema.methods = new VaultMethodSchema[](9);

        schema.methods[0].name = "spendableQuote";
        schema.methods[0].description =
            unicode"Quote available to the compounding engine (excluding commission). / 可用于复投的报价币（不含佣金）。";
        schema.methods[0].inputs = new FieldDescriptor[](0);
        schema.methods[0].outputs = new FieldDescriptor[](1);
        schema.methods[0].outputs[0] = FieldDescriptor("spendable", "uint256", "Spendable quote", 18);
        schema.methods[0].approvals = new ApproveAction[](0);

        schema.methods[1].name = "commissionAccrued";
        schema.methods[1].description =
        unicode"Commission accrued to the factory fee receiver. / 已计提给工厂手续费接收方的佣金。";
        schema.methods[1].inputs = new FieldDescriptor[](0);
        schema.methods[1].outputs = new FieldDescriptor[](1);
        schema.methods[1].outputs[0] = FieldDescriptor("accrued", "uint256", "Accrued commission", 18);
        schema.methods[1].approvals = new ApproveAction[](0);

        schema.methods[2].name = "sync";
        schema.methods[2].description =
        unicode"Recognize revenue that arrived without a wake call. / 手动同步未自动识别的收益。";
        schema.methods[2].inputs = new FieldDescriptor[](0);
        schema.methods[2].outputs = new FieldDescriptor[](0);
        schema.methods[2].approvals = new ApproveAction[](0);
        schema.methods[2].isWriteMethod = true;

        schema.methods[3].name = "syncCommission";
        schema.methods[3].description =
        unicode"Recognize revenue and split the factory commission. / 同步收益并计提工厂佣金。";
        schema.methods[3].inputs = new FieldDescriptor[](0);
        schema.methods[3].outputs = new FieldDescriptor[](0);
        schema.methods[3].approvals = new ApproveAction[](0);
        schema.methods[3].isWriteMethod = true;

        schema.methods[4].name = "pendingToken";
        schema.methods[4].description =
        unicode"Tokens bought and awaiting pairing into liquidity. / 已买入、等待注入流动性的代币。";
        schema.methods[4].inputs = new FieldDescriptor[](0);
        schema.methods[4].outputs = new FieldDescriptor[](1);
        schema.methods[4].outputs[0] = FieldDescriptor("pending", "uint256", "Pending tokens", 18);
        schema.methods[4].approvals = new ApproveAction[](0);

        schema.methods[5].name = "averageCost";
        schema.methods[5].description =
        unicode"Average quote paid per token across compounds. / 历次复投的平均成本。";
        schema.methods[5].inputs = new FieldDescriptor[](0);
        schema.methods[5].outputs = new FieldDescriptor[](1);
        schema.methods[5].outputs[0] = FieldDescriptor("cost", "uint256", "Average cost (quote per token)", 18);
        schema.methods[5].approvals = new ApproveAction[](0);

        schema.methods[6].name = "price";
        schema.methods[6].description =
        unicode"Current pool price in quote per token. / 当前池价（每枚代币的报价币价格）。";
        schema.methods[6].inputs = new FieldDescriptor[](0);
        schema.methods[6].outputs = new FieldDescriptor[](1);
        schema.methods[6].outputs[0] = FieldDescriptor("price", "uint256", "Pool price", 18);
        schema.methods[6].approvals = new ApproveAction[](0);

        schema.methods[7].name = "compound";
        schema.methods[7].description =
            unicode"Buy the token with spendable tax revenue. Requires graduation. / 用可支配税收买入代币，需已毕业到 DEX。";
        schema.methods[7].inputs = new FieldDescriptor[](0);
        schema.methods[7].outputs = new FieldDescriptor[](0);
        schema.methods[7].approvals = new ApproveAction[](0);
        schema.methods[7].isWriteMethod = true;

        schema.methods[8].name = "addLiquidity";
        schema.methods[8].description =
            unicode"Pair pending tokens with quote and burn the LP. / 将待配对的代币与报价币组成 LP 并销毁。";
        schema.methods[8].inputs = new FieldDescriptor[](0);
        schema.methods[8].outputs = new FieldDescriptor[](0);
        schema.methods[8].approvals = new ApproveAction[](0);
        schema.methods[8].isWriteMethod = true;
    }
}
