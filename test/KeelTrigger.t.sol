// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelVault} from "../src/keel/KeelVault.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";
import {IFlapTaxTokenV3} from "../src/flap/IFlapTaxTokenV3.sol";
import {IPortalTypes} from "../src/flap/IPortal.sol";
import {IPortalLensLike} from "../src/keel/interfaces/IPortalLensLike.sol";
import {MockERC20, MockPair, MockRouter, MockTriggerService} from "./mocks/Mocks.sol";

contract KeelTriggerTest is Test {
    address constant VAULT_PORTAL = 0x90497450f2a706f1951b5bdda52B4E5d16f34C06;
    address constant PORTAL = 0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0;
    address constant GUARDIAN = 0x9e27098dcD8844bcc6287a557E0b4D09C86B8a4b;
    address constant FEE_RECEIVER = address(0xFEE);
    address constant WBNB = 0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c;

    KeelVaultFactory factory;
    KeelVault vault;
    MockERC20 token;
    MockRouter router;
    MockPair pair;
    MockTriggerService triggerService;

    function setUp() public {
        vm.chainId(56);
        token = new MockERC20();
        router = new MockRouter(WBNB, address(token), 1000e18);
        pair = new MockPair(WBNB, address(token));
        pair.setReserves(1e18, 1000e18);
        triggerService = new MockTriggerService();

        factory = new KeelVaultFactory(FEE_RECEIVER, address(router), address(triggerService));
        vm.prank(VAULT_PORTAL);
        vault = KeelVault(payable(factory.newVault(address(token), address(0), address(this), abi.encode(_cfg()))));

        vm.mockCall(
            address(token), abi.encodeWithSelector(IFlapTaxTokenV3.taxRate.selector), abi.encode(uint16(300))
        );
        vm.deal(address(this), 100 ether);
        _mockState(4, address(pair));
    }

    function _cfg() internal pure returns (KeelConfig memory) {
        return KeelConfig({
            minCompoundQuote: 0.01 ether,
            maxSlippageBps: 300,
            dipThresholdBps: 1_000,
            dipBurnBps: 5_000,
            compoundInterval: 3_600
        });
    }

    function _mockState(uint8 status, address pool) internal {
        IPortalTypes.TokenStateV8Safe memory state = IPortalTypes.TokenStateV8Safe({
            status: status,
            reserve: 0,
            circulatingSupply: 0,
            price: 0,
            tokenVersion: 6,
            r: 0,
            h: 0,
            k: 0,
            dexSupplyThresh: 0,
            quoteTokenAddress: address(0),
            nativeToQuoteSwapEnabled: false,
            extensionID: bytes32(0),
            buyTaxRate: 300,
            sellTaxRate: 300,
            pool: pool,
            progress: 0,
            lpFeeProfile: 0,
            dexId: 0
        });
        vm.mockCall(
            PORTAL,
            abi.encodeWithSelector(IPortalLensLike.getTokenV8Safe.selector, address(token)),
            abi.encode(state)
        );
    }

    function _fund(uint256 amount) internal {
        (bool ok,) = address(vault).call{value: amount}("");
        assertTrue(ok, "fund failed");
    }

    function test_armTrigger_recordsRequestAndPaysFee() public {
        _fund(1 ether);
        vault.armTrigger(uint64(block.timestamp + 3_600));

        uint256 fee = triggerService.fee();
        assertEq(address(triggerService).balance, fee);
        assertEq(triggerService.requester(1), address(vault));
        assertEq(triggerService.nextId(), 2);
        assertEq(vault.accountedQuote(), 1 ether - fee);
        assertEq(vault.spendableQuote(), 0.98 ether - fee);
    }

    function test_armTrigger_revertsWhenNotConfigured() public {
        KeelVaultFactory noTrigger = new KeelVaultFactory(FEE_RECEIVER, address(router), address(0));
        vm.prank(VAULT_PORTAL);
        KeelVault vault2 =
            KeelVault(payable(noTrigger.newVault(address(token), address(0), address(this), abi.encode(_cfg()))));

        (bool ok,) = address(vault2).call{value: 1 ether}("");
        assertTrue(ok);

        vm.expectRevert(KeelVault.NotConfigured.selector);
        vault2.armTrigger(0);
    }

    function test_armTrigger_revertsBelowFee() public {
        _fund(0.0001 ether);
        vm.expectRevert(KeelVault.BelowMinCompound.selector);
        vault.armTrigger(0);
    }

    function test_trigger_onlyTriggerService() public {
        vm.expectRevert(KeelVault.OnlyTriggerService.selector);
        vault.trigger(1);
    }

    function test_trigger_compoundsAndRearms() public {
        _fund(1 ether);
        vault.armTrigger(uint64(block.timestamp + 3_600));

        vm.prank(address(triggerService));
        vault.trigger(1);

        assertGt(vault.pendingToken(), 0);
        assertEq(triggerService.requester(2), address(vault));
        assertEq(triggerService.nextId(), 3);
    }

    function test_trigger_whenPausedDoesNotCompoundOrRearm() public {
        _fund(1 ether);
        vault.armTrigger(uint64(block.timestamp + 3_600));

        vm.prank(GUARDIAN);
        vault.pause();

        vm.prank(address(triggerService));
        vault.trigger(1);

        assertEq(vault.pendingToken(), 0);
        assertEq(triggerService.nextId(), 2); // only the manual arm
    }

    function test_compoundFromTrigger_onlySelf() public {
        vm.expectRevert(KeelVault.OnlySelf.selector);
        vault.compoundFromTrigger();
    }
}
