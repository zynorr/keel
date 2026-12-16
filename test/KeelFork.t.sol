// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelVault} from "../src/keel/KeelVault.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";

/// @notice Fork smoke test. Runs only when BSC_RPC_URL is set.
/// @dev Verifies factory wiring against a real BSC fork. Full launch-flow fork tests
///      (real VaultPortal + tax token) are the next step after the audit submission.
contract KeelForkTest is Test {
    address constant VAULT_PORTAL = 0x90497450f2a706f1951b5bdda52B4E5d16f34C06;
    address constant BSC_ROUTER = 0x10ED43C718714eb63d5aA57B78B54704E256024E;
    address constant BSC_TRIGGER = 0xcf4EE25035CF883895110f367F5BA8172416a7F9;

    function test_fork_factoryWiring() public {
        string memory rpc = vm.envOr("BSC_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
            return;
        }
        vm.createSelectFork(rpc);
        assertEq(block.chainid, 56);

        KeelVaultFactory factory = new KeelVaultFactory(address(0xFEE), BSC_ROUTER, BSC_TRIGGER);
        assertEq(factory.router(), BSC_ROUTER);
        assertEq(factory.triggerService(), BSC_TRIGGER);
        assertEq(factory.factorySpecVersion(), "v2.4");
        assertTrue(factory.isQuoteTokenSupported(address(0)));
        assertFalse(factory.isQuoteTokenSupported(0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c));

        KeelConfig memory cfg = KeelConfig({
            minCompoundQuote: 0.01 ether,
            maxSlippageBps: 300,
            dipThresholdBps: 1_000,
            dipBurnBps: 5_000,
            compoundInterval: 3_600
        });

        vm.prank(VAULT_PORTAL);
        KeelVault vault =
            KeelVault(payable(factory.newVault(address(0xBEEF), address(0), address(this), abi.encode(cfg))));

        assertEq(vault.factory(), address(factory));
        assertEq(vault.router(), BSC_ROUTER);
        assertEq(vault.triggerService(), BSC_TRIGGER);
        assertEq(vault.vaultQuoteToken(), address(0));
    }
}
