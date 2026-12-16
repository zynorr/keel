// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";

/// @notice Deploys the Keel factory with the chain's canonical Pancake router + Trigger Service.
/// @dev Env:
///   KEEL_FEE_RECEIVER   (required) commission receiver
///   KEEL_ROUTER         (optional) overrides the default Pancake V2 router
///   KEEL_TRIGGER_SERVICE(optional) overrides the default Flap Trigger Service
///
/// Run:
///   forge script script/DeployKeel.s.sol --rpc-url $BSC_RPC_URL --broadcast
contract DeployKeel is Script {
    address constant BSC_ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant BSC_TRIGGER = 0xcf4EE25035CF883895110f367F5BA8172416a7F9;
    address constant BSC_TESTNET_TRIGGER = 0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2;

    function run() external returns (KeelVaultFactory factory) {
        uint256 chainId = block.chainid;

        address router;
        address triggerService;

        if (chainId == 56) {
            router = vm.envOr("KEEL_ROUTER", BSC_ROUTER);
            triggerService = vm.envOr("KEEL_TRIGGER_SERVICE", BSC_TRIGGER);
        } else if (chainId == 97) {
            // Testnet router must be supplied explicitly after verifying it on-chain.
            router = vm.envAddress("KEEL_ROUTER");
            triggerService = vm.envOr("KEEL_TRIGGER_SERVICE", BSC_TESTNET_TRIGGER);
        } else {
            router = vm.envAddress("KEEL_ROUTER");
            triggerService = vm.envAddress("KEEL_TRIGGER_SERVICE");
        }

        address feeReceiver = vm.envAddress("KEEL_FEE_RECEIVER");

        vm.startBroadcast();
        factory = new KeelVaultFactory(feeReceiver, router, triggerService);
        vm.stopBroadcast();

        console2.log("KeelVaultFactory:", address(factory));
        console2.log("beacon:", factory.beacon());
        console2.log("feeReceiver:", factory.feeReceiver());
        console2.log("router:", factory.router());
        console2.log("triggerService:", factory.triggerService());
    }
}
