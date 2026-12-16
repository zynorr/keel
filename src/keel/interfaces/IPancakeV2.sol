// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Minimal PancakeSwap V2 router surface used by Keel.
/// @dev Matches the Uniswap V2 router ABI that PancakeSwap V2 implements on BSC.
interface IPancakeV2Router02 {
    function WETH() external view returns (address);

    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external
        view
        returns (uint256[] memory amounts);

    function swapExactETHForTokensSupportingFeeOnTransferTokens(
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external payable;

    function addLiquidityETH(
        address token,
        uint256 amountTokenDesired,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address to,
        uint256 deadline
    ) external payable returns (uint256 amountToken, uint256 amountETH, uint256 liquidity);
}

/// @notice Minimal PancakeSwap V2 pair surface used for price + reserves.
interface IPancakeV2Pair {
    function token0() external view returns (address);

    function token1() external view returns (address);

    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
}
