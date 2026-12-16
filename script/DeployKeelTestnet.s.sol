// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";

/// @notice Deploys KeelVaultFactory to BNB Chain testnet (chainId 97).
/// @dev Router verified on-chain: WETH() == testnet WBNB 0xae13...
/// Run:
///   $env:KEEL_FEE_RECEIVER="0x..."
///   forge script script/DeployKeelTestnet.s.sol --rpc-url $BSC_TESTNET_RPC_URL `
///     --private-key $PRIVATE_KEY --broadcast --slow
contract DeployKeelTestnet is Script {
    address constant PANCAKE_TESTNET_ROUTER = 0x9Ac64Cc6e4415144C455BD8E4837Fea55603e5c3;
    address constant FLAP_TESTNET_TRIGGER = 0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2;

    function run() external returns (KeelVaultFactory factory) {
        require(block.chainid == 97, "KeelTestnet: chainId must be 97");
        address feeReceiver = vm.envAddress("KEEL_FEE_RECEIVER");

        vm.startBroadcast();
        factory = new KeelVaultFactory(feeReceiver, PANCAKE_TESTNET_ROUTER, FLAP_TESTNET_TRIGGER);
        vm.stopBroadcast();

        string memory json = string.concat(
            '{"chainId":97,"factory":"',
            vm.toString(address(factory)),
            '","feeReceiver":"',
            vm.toString(feeReceiver),
            '","router":"',
            vm.toString(PANCAKE_TESTNET_ROUTER),
            '","triggerService":"',
            vm.toString(FLAP_TESTNET_TRIGGER),
            '"}'
        );
        vm.createDir("deployments", true);
        vm.writeFile("deployments/testnet.json", json);

        console2.log("KeelVaultFactory (testnet):", address(factory));
        console2.log("feeReceiver:", feeReceiver);
        console2.log("router:", PANCAKE_TESTNET_ROUTER);
        console2.log("triggerService:", FLAP_TESTNET_TRIGGER);
        console2.log("wrote deployments/testnet.json");
    }
}
