// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {ClonesUpgradeable} from "@openzeppelin-contracts-upgradeable/proxy/ClonesUpgradeable.sol";

import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";
import {IPortal, IPortalTypes, IPortalCommonTypes} from "../src/flap/IPortal.sol";
import {IVaultPortal, IVaultPortalTypes} from "../src/flap/IVaultPortal.sol";
import {IPortalLensLike} from "../src/keel/interfaces/IPortalLensLike.sol";

/// @notice Deploys Keel to a local Anvil fork of BSC and launches a real Tax Token V3 + Keel vault.
/// @dev Used only for UI validation on a fork. Writes `deployments/fork.json` for the manifest.
/// Run:
///   anvil --fork-url $BSC_RPC_URL --chain-id 56 --port 8545
///   $env:KEEL_FEE_RECEIVER="0xf39F..."
///   forge script script/DeployKeelFork.s.sol --rpc-url http://127.0.0.1:8545 --broadcast \
///     --private-key $ANVIL_PK --slow
contract DeployKeelFork is Script {
    address constant PORTAL = 0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0;
    address constant VAULT_PORTAL = 0x90497450f2a706f1951b5bdda52B4E5d16f34C06;
    address constant TOKEN_IMPL_TAXED_V3 = 0x024f18294970B5c76c0691b87f138A0317156422;
    address constant PANCAKE_ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant TRIGGER_SERVICE = 0xcf4EE25035CF883895110f367F5BA8172416a7F9;

    function run() external {
        address feeReceiver = vm.envAddress("KEEL_FEE_RECEIVER");

        (bytes32 salt, address predicted) = _findLaunchableSalt();
        console2.log("vanity salt found for token:", predicted);

        IVaultPortalTypes.NewTokenV6WithVaultParams memory params = _buildParams(salt);
        params.quoteAmt = 0.01 ether;

        vm.startBroadcast();
        KeelVaultFactory factory = new KeelVaultFactory(feeReceiver, PANCAKE_ROUTER, TRIGGER_SERVICE);
        params.vaultFactory = address(factory);
        address token = IVaultPortal(payable(VAULT_PORTAL)).newTokenV6WithVault{value: params.quoteAmt}(params);
        vm.stopBroadcast();

        require(token == predicted, "KeelFork: token prediction mismatch");

        IVaultPortalTypes.VaultInfo memory info = IVaultPortal(payable(VAULT_PORTAL)).getVault(token);
        require(info.vaultFactory == address(factory), "KeelFork: factory mismatch");

        string memory json = string.concat(
            '{"chainId":',
            vm.toString(block.chainid),
            ',"factory":"',
            vm.toString(address(factory)),
            '","token":"',
            vm.toString(token),
            '","vault":"',
            vm.toString(info.vault),
            '","router":"',
            vm.toString(PANCAKE_ROUTER),
            '"}'
        );
        vm.createDir("deployments", true);
        vm.writeFile("deployments/fork.json", json);

        console2.log("KeelVaultFactory:", address(factory));
        console2.log("Token:", token);
        console2.log("Vault:", info.vault);
        console2.log("wrote deployments/fork.json");
    }

    function _buildParams(bytes32 salt)
        internal
        pure
        returns (IVaultPortalTypes.NewTokenV6WithVaultParams memory params)
    {
        params = IVaultPortalTypes.NewTokenV6WithVaultParams({
            name: "Keel Fork Token",
            symbol: "KEELT",
            meta: "",
            dexThresh: IPortalCommonTypes.DexThreshType.FOUR_FIFTHS,
            salt: salt,
            migratorType: IPortalTypes.MigratorType.V2_MIGRATOR,
            quoteToken: address(0),
            quoteAmt: 0,
            permitData: "",
            extensionID: bytes32(0),
            extensionData: "",
            dexId: IPortalTypes.DEXId.DEX0,
            lpFeeProfile: IPortalTypes.V3LPFeeProfile.LP_FEE_PROFILE_STANDARD,
            buyTaxRate: 300,
            sellTaxRate: 300,
            taxDuration: uint64(365 days),
            antiFarmerDuration: uint64(1 days),
            mktBps: 10_000,
            deflationBps: 0,
            dividendBps: 0,
            lpBps: 0,
            minimumShareBalance: 0,
            dividendToken: address(0),
            commissionReceiver: address(0),
            tokenVersion: IPortalTypes.TokenVersion.TOKEN_TAXED_V3,
            vaultFactory: address(0),
            vaultData: abi.encode(
                KeelConfig({
                    minCompoundQuote: 0.01 ether,
                    maxSlippageBps: 300,
                    dipThresholdBps: 1_000,
                    dipBurnBps: 5_000,
                    compoundInterval: 3_600
                })
            )
        });
    }

    function _findLaunchableSalt() internal returns (bytes32 salt, address predicted) {
        uint256 seed = uint256(keccak256(abi.encodePacked(block.number, block.timestamp, msg.sender)));

        for (uint256 i = 0; i < 1_000_000; i++) {
            seed++;
            salt = bytes32(seed);
            predicted = ClonesUpgradeable.predictDeterministicAddress(TOKEN_IMPL_TAXED_V3, salt, PORTAL);

            if (uint16(uint160(predicted)) != 0x7777) continue;

            IPortalTypes.SaltLockEntry memory lock = IPortal(PORTAL).getSaltLock(salt);
            if (lock.locker != address(0)) continue;

            (bool known, uint8 status) = _tokenStatus(predicted);
            if (!known || status == 0) return (salt, predicted);
        }

        revert("KeelFork: no launchable vanity salt");
    }

    function _tokenStatus(address token) internal view returns (bool known, uint8 status) {
        (bool ok, bytes memory data) =
            PORTAL.staticcall(abi.encodeWithSelector(IPortalLensLike.getTokenV8Safe.selector, token));
        if (!ok || data.length < 32) return (false, 0);
        return (true, abi.decode(data, (uint8)));
    }
}
