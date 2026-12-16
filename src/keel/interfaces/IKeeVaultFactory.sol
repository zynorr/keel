// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Minimal factory surface a Keel vault relies on.
interface IKeeVaultFactory {
    /// @notice Address that receives the vault's commission.
    function feeReceiver() external view returns (address);
}
