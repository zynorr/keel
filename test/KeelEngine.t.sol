// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {KeelVaultFactory} from "../src/keel/KeelVaultFactory.sol";
import {KeelVault} from "../src/keel/KeelVault.sol";
import {KeelConfig} from "../src/keel/KeelTypes.sol";
import {IFlapTaxTokenV3} from "../src/flap/IFlapTaxTokenV3.sol";
import {IPortalTypes} from "../src/flap/IPortal.sol";
import {IPortalLensLike} from "../src/keel/interfaces/IPortalLensLike.sol";
import {MockERC20, MockPair, MockRouter} from "./mocks/Mocks.sol";

contract KeelEngineTest is Test {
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

    function setUp() public {
        vm.chainId(56);
        token = new MockERC20();
        router = new MockRouter(WBNB, address(token), 1000e18);
        pair = new MockPair(WBNB, address(token));
        pair.setReserves(1e18, 1000e18); // 0.001 BNB per token

        factory = new KeelVaultFactory(FEE_RECEIVER, address(router), address(0), address(0));

        vm.prank(VAULT_PORTAL);
        vault = KeelVault(payable(factory.newVault(address(token), address(0), address(this), abi.encode(_cfg()))));

        vm.mockCall(
            address(token), abi.encodeWithSelector(IFlapTaxTokenV3.taxRate.selector), abi.encode(uint16(300))
        );
        vm.deal(address(this), 1_000 ether);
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

    function test_compound_revertsBeforeMigration() public {
        _mockState(1, address(0));
        _fund(1 ether);
        vm.expectRevert(KeelVault.NotMigrated.selector);
        vault.compound();
    }

    function test_compound_revertsBelowMin() public {
        _fund(0.005 ether);
        vm.expectRevert(KeelVault.BelowMinCompound.selector);
        vault.compound();
    }

    function test_compound_buysTokens() public {
        _fund(1 ether);
        vault.compound();

        // 1 BNB − 2% commission = 0.98 BNB spent; 1000 tokens per BNB.
        assertEq(vault.cumulativeQuoteSpent(), 0.98 ether);
        assertEq(vault.pendingToken(), 980 ether);
        assertEq(vault.cumulativeTokenBought(), 980 ether);
        assertEq(vault.accountedQuote(), 0.02 ether); // commission lien, not yet claimed
        assertEq(vault.commissionAccrued(), 0.02 ether);
        assertGt(vault.lastCompound(), 0);
    }

    function test_compound_blocksWhenPaused() public {
        vm.prank(GUARDIAN);
        vault.pause();

        _fund(1 ether);
        vm.expectRevert(KeelVault.ContractPaused.selector);
        vault.compound();
    }

    function test_price_and_polValue() public {
        assertEq(vault.price(), 1e15); // 0.001 BNB per token
        _fund(1 ether);
        vault.compound();
        assertApproxEqAbs(vault.polValueQuote(), 0.98 ether, 1);
        assertEq(vault.averageCost(), 1e15);
    }

    function test_addLiquidity_pairsAndBurnsLp() public {
        _fund(1 ether);
        vault.compound();

        _fund(1 ether); // fresh quote for the pairing
        vault.addLiquidity();

        assertEq(vault.pendingToken(), 0);
        assertEq(vault.quoteToLp(), 0.98 ether);
        assertEq(vault.lpBurned(), 0.98 ether);
        assertEq(vault.accountedQuote(), 0.04 ether); // commission lien for both inflows
        assertEq(token.balanceOf(address(router)), 980 ether);
    }

    function test_addLiquidity_partialWhenQuoteShort() public {
        _fund(1 ether);
        vault.compound();

        _fund(0.1 ether); // only 0.098 spendable
        vault.addLiquidity();

        // 0.098 BNB buys 98 tokens at the current ratio; the rest stays pending.
        assertEq(vault.quoteToLp(), 0.098 ether);
        assertEq(vault.pendingToken(), 882 ether);
        assertEq(token.balanceOf(address(router)), 98 ether);
    }

    function test_addLiquidity_revertsWhenNothingPending() public {
        _fund(1 ether);
        vm.expectRevert(KeelVault.NothingPending.selector);
        vault.addLiquidity();
    }

    function test_compound_dipBurnsShare() public {
        _fund(1 ether);
        vault.compound(); // avg cost 0.001 BNB/token

        // Drop the pool price to 0.0005 BNB/token → >10% below the average cost.
        pair.setReserves(1e18, 2000e18);

        _fund(1 ether);
        vault.compound();

        // First compound leaves 980 pending; the dip buy adds 490 more after burning 490.
        assertEq(vault.pendingToken(), 1_470 ether);
        assertEq(token.balanceOf(address(vault.DEAD())), 490 ether);
    }

    function test_compound_revertsOnSlippage() public {
        _fund(1 ether);
        router.setSwapRate(500e18); // swap delivers half of the quoted amount

        vm.expectRevert();
        vault.compound();
    }

    function test_uiSchema_includesEngineMethods() public {
        // Covered in KeelCoreTest; engine smoke check keeps the surface stable.
        assertEq(vault.vaultUISchema().methods.length, 9);
    }
}
