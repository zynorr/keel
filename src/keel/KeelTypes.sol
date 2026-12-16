// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Configuration encoded into `vaultData` at launch and stored per vault.
/// @dev ABI-encoded as a single tuple: `abi.encode(KeelConfig)`.
/// @param minCompoundQuote Minimum spendable quote (wei) required before a compound can run.
/// @param maxSlippageBps Maximum slippage tolerated on a buy, in basis points (max 2000 = 20%).
/// @param dipThresholdBps A compound is a "dip" when the pool price is at least this far below
///        the vault's average cost basis (max 5000 = 50%).
/// @param dipBurnBps Share of tokens bought during a dip that is burned instead of paired (max 10000).
/// @param compoundInterval Seconds between automatic trigger re-arms. 0 disables auto-compounding.
struct KeelConfig {
    uint256 minCompoundQuote;
    uint16 maxSlippageBps;
    uint16 dipThresholdBps;
    uint16 dipBurnBps;
    uint64 compoundInterval;
}
