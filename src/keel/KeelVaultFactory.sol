// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {VaultFactoryBaseV2} from "../flap/VaultFactoryBaseV2.sol";
import {IVaultFactory, IVaultFactoryValidationV2} from "../flap/IVaultFactory.sol";
import {VaultDataSchema, FieldDescriptor, FactoryPolicy} from "../flap/IVaultSchemasV1.sol";
import {KeelVault} from "./KeelVault.sol";
import {KeelConfig} from "./KeelTypes.sol";
import {BeaconProxy} from "@openzeppelin/proxy/beacon/BeaconProxy.sol";
import {UpgradeableBeacon} from "@openzeppelin/proxy/beacon/UpgradeableBeacon.sol";

/// @title KeelVaultFactory
/// @notice Permissionless Flap vault factory for the Keel protocol-owned-liquidity vault.
///
/// @dev  ── LAUNCH PATH ────────────────────────────────────────────────────────
/// The factory is used through `VaultPortal.newTokenV6WithVault`:
///   • `tokenVersion = TOKEN_TAXED_V3` (6)
///   • salt suffix `7777`
///   • `mktBps > 0` — the vault receives that share of the tax
///   • `quoteToken = address(0)` — native BNB only in v1
///
/// The factory deploys one BeaconProxy per token, so the Guardian can fix a
/// production issue across every Keel vault at once (the low-risk badge path).
contract KeelVaultFactory is VaultFactoryBaseV2 {
    // ── Errors ───────────────────────────────────────────────────────────────
    error OnlyGuardian();
    error InvalidFeeReceiver();
    error InvalidVaultConfig();
    error UnsupportedQuoteToken();

    // ── Events ───────────────────────────────────────────────────────────────
    event KeelVaultCreated(address indexed taxToken, address indexed vault, address indexed creator);
    event KeelFeeReceiverUpdated(address indexed oldReceiver, address indexed newReceiver);
    event KeelVaultImplementationUpgraded(address indexed newImplementation);

    /// @notice Minimum share of the tax routed to the vault (30%).
    uint16 public constant MIN_VAULT_BPS = 3_000;

    /// @notice Beacon that every Keel vault proxy delegates to.
    address public immutable beacon;

    /// @notice Receives the commission accrued by every Keel vault.
    address public feeReceiver;

    /// @notice PancakeSwap V2 router wired into every vault.
    address public immutable router;

    /// @notice Flap Trigger Service wired into every vault (may be address(0)).
    address public immutable triggerService;

    /// @notice Flap VaultEx wired into every vault (may be address(0)).
    address public immutable vaultEx;

    modifier onlyGuardian() {
        if (msg.sender != _getGuardian()) revert OnlyGuardian();
        _;
    }

    constructor(address feeReceiver_, address router_, address triggerService_, address vaultEx_) {
        if (feeReceiver_ == address(0) || router_ == address(0)) revert InvalidFeeReceiver();
        feeReceiver = feeReceiver_;
        router = router_;
        triggerService = triggerService_;
        vaultEx = vaultEx_;

        KeelVault implementation = new KeelVault();
        beacon = address(new UpgradeableBeacon(address(implementation)));
    }

    // ─────────────────────────────────────────────────────────────────────────
    // IVaultFactory
    // ─────────────────────────────────────────────────────────────────────────

    /// @inheritdoc IVaultFactory
    /// @dev `taxToken` is the CREATE2-predicted address: the token does not exist yet.
    function newVault(address taxToken, address quoteToken, address creator, bytes calldata vaultData)
        external
        override
        returns (address vault)
    {
        if (msg.sender != _getVaultPortal()) revert OnlyVaultPortal();
        if (quoteToken != address(0)) revert UnsupportedQuoteToken();

        KeelConfig memory cfg = abi.decode(vaultData, (KeelConfig));
        if (!_validConfig(cfg)) revert InvalidVaultConfig();

        vault = address(
            new BeaconProxy(
                beacon,
                abi.encodeCall(
                    KeelVault.initialize,
                    (taxToken, quoteToken, address(this), router, triggerService, vaultEx, cfg)
                )
            )
        );

        emit KeelVaultCreated(taxToken, vault, creator);
    }

    /// @inheritdoc IVaultFactory
    /// @dev Keel v1 only handles native BNB revenue. Returning true for an ERC-20
    ///      would strand that token's tax revenue in a vault that cannot spend it.
    function isQuoteTokenSupported(address quoteToken) external pure override returns (bool supported) {
        supported = quoteToken == address(0);
    }

    /// @notice Factory spec revision. v2.4 opts into the normalized validation flow.
    function factorySpecVersion() public pure override returns (string memory) {
        return "v2.4";
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Factory metadata + validation
    // ─────────────────────────────────────────────────────────────────────────

    /// @dev Enforced by VaultPortal before the token is created. Mirrors the UI policies.
    function _validateBeforeLaunch(IVaultFactoryValidationV2.LaunchValidationDataV1 memory data)
        internal
        pure
        override
        returns (bool success, string memory reason)
    {
        if (data.quoteToken != address(0)) return (false, "Keel: native BNB quote only");
        if (uint8(data.tokenVersion) != 6) return (false, "Keel: TOKEN_TAXED_V3 only");
        if (data.vaultBps < MIN_VAULT_BPS) return (false, "Keel: mktBps must be >= 3000");
        if (uint256(data.buyTaxRate) + uint256(data.sellTaxRate) == 0) {
            return (false, "Keel: a tax token is required");
        }
        return (true, "");
    }

    /// @dev Machine-readable hints for Flap's launch UI.
    function tokenCreationPolicies() public pure override returns (FactoryPolicy[] memory policies) {
        policies = new FactoryPolicy[](3);

        policies[0] = FactoryPolicy({
            target: "quoteToken",
            operator: "eq",
            value: abi.encode(address(0)),
            description: "Keel v1 accepts native BNB as the quote token."
        });
        policies[1] = FactoryPolicy({
            target: "mktBps",
            operator: "gte",
            value: abi.encode(uint256(MIN_VAULT_BPS)),
            description: "At least 30% of the tax must be routed to the Keel vault."
        });
        policies[2] = FactoryPolicy({
            target: "buyTaxRate",
            operator: "gt",
            value: abi.encode(uint256(0)),
            description: "Keel compounds a tax stream: at least one tax rate must be non-zero."
        });
    }

    /// @notice Schema describing the ABI-encoded `vaultData` accepted by `newVault`.
    function vaultDataSchema() public pure override returns (VaultDataSchema memory schema) {
        schema.description =
            unicode"Creates a Keel protocol-owned-liquidity vault. After the token graduates to PancakeSwap, keepers use the tax revenue to buy the token, pair it with BNB into the pool, and burn the LP. / 创建 Keel 协议自有流动性金库：代币毕业到 PancakeSwap 后，将税收买回代币并与 BNB 组成 LP 后销毁。";

        schema.fields = new FieldDescriptor[](5);
        schema.fields[0] = FieldDescriptor(
            "minCompoundQuote",
            "uint256",
            "Minimum spendable quote before a compound can run (BNB)",
            18
        );
        schema.fields[1] =
            FieldDescriptor("maxSlippageBps", "uint16", "Max buy slippage in basis points (max 2000)", 0);
        schema.fields[2] = FieldDescriptor(
            "dipThresholdBps",
            "uint16",
            "Price below average cost by this many bps counts as a dip (max 5000)",
            0
        );
        schema.fields[3] =
            FieldDescriptor("dipBurnBps", "uint16", "Share of dip-bought tokens to burn, in bps (max 10000)", 0);
        schema.fields[4] = FieldDescriptor(
            "compoundInterval",
            "uint256",
            "Seconds between automatic compounds; 0 disables auto-compounding",
            0
        );
        schema.isArray = false;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Beacon / Guardian administration
    // ─────────────────────────────────────────────────────────────────────────

    /// @notice Upgrade the implementation behind every Keel vault proxy.
    function upgradeVaultImplementation(address newImplementation) external onlyGuardian {
        if (newImplementation == address(0)) revert InvalidVaultConfig();
        UpgradeableBeacon(beacon).upgradeTo(newImplementation);
        emit KeelVaultImplementationUpgraded(newImplementation);
    }

    /// @notice Permanently lock the beacon. Irreversible.
    function lockVaultUpgrades() external onlyGuardian {
        UpgradeableBeacon(beacon).renounceOwnership();
    }

    /// @notice Whether upgrades are permanently locked.
    function isVaultUpgradesLocked() external view returns (bool locked) {
        locked = UpgradeableBeacon(beacon).owner() == address(0);
    }

    /// @notice Current implementation behind the beacon.
    function beaconImplementation() external view returns (address) {
        return UpgradeableBeacon(beacon).implementation();
    }

    /// @notice Update the commission receiver. Guardian-only.
    function setFeeReceiver(address newReceiver) external onlyGuardian {
        if (newReceiver == address(0)) revert InvalidFeeReceiver();
        emit KeelFeeReceiverUpdated(feeReceiver, newReceiver);
        feeReceiver = newReceiver;
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Internal helpers
    // ─────────────────────────────────────────────────────────────────────────

    function _validConfig(KeelConfig memory cfg) internal pure returns (bool) {
        if (cfg.minCompoundQuote == 0) return false;
        if (cfg.maxSlippageBps > 2_000) return false;
        if (cfg.dipThresholdBps > 5_000) return false;
        if (cfg.dipBurnBps > 10_000) return false;
        if (cfg.compoundInterval != 0 && cfg.compoundInterval < 300) return false;
        return true;
    }
}
