// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice Minimal mintable ERC-20 used only in tests.
contract MockERC20 {
    string public name = "Mock";
    string public symbol = "MOCK";
    uint8 public decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        _transfer(from, to, amount);
        return true;
    }

    function _transfer(address from, address to, uint256 amount) internal {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
    }
}

/// @notice Minimal Pancake V2 pair used for price/reserve reads.
contract MockPair {
    address public token0;
    address public token1;
    uint112 private reserve0;
    uint112 private reserve1;
    uint32 private blockTimestampLast;

    constructor(address token0_, address token1_) {
        token0 = token0_;
        token1 = token1_;
    }

    function setReserves(uint112 reserve0_, uint112 reserve1_) external {
        reserve0 = reserve0_;
        reserve1 = reserve1_;
        blockTimestampLast = uint32(block.timestamp);
    }

    function getReserves() external view returns (uint112, uint112, uint32) {
        return (reserve0, reserve1, blockTimestampLast);
    }
}

/// @notice Minimal Flap Trigger Service mock: fixed fee + request recording.
contract MockTriggerService {
    uint256 public fee = 0.0002 ether;
    uint256 public nextId = 1;
    mapping(uint256 => address) public requester;
    mapping(uint256 => uint64) public executeAfterOf;

    function setFee(uint256 fee_) external {
        fee = fee_;
    }

    function getFee() external view returns (uint256) {
        return fee;
    }

    function requestTrigger(uint64 executeAfter) external payable returns (uint256 requestId) {
        require(msg.value >= fee, "fee");
        requestId = nextId++;
        requester[requestId] = msg.sender;
        executeAfterOf[requestId] = executeAfter;
    }
}

contract MockRouter {
    address private immutable _weth;
    address private immutable _token;

    /// @dev Tokens per wei, scaled by 1e18 (1000e18 = 1000 tokens per BNB).
    uint256 public rate;
    /// @dev Rate actually used by the swap; differs from `rate` to simulate slippage.
    uint256 public swapRate;

    constructor(address weth_, address token_, uint256 rate_) {
        _weth = weth_;
        _token = token_;
        rate = rate_;
        swapRate = rate_;
    }

    function WETH() external view returns (address) {
        return _weth;
    }

    function setRate(uint256 rate_) external {
        rate = rate_;
    }

    function setSwapRate(uint256 rate_) external {
        swapRate = rate_;
    }

    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external
        view
        returns (uint256[] memory amounts)
    {
        require(path.length == 2 && path[0] == _weth && path[1] == _token, "path");
        amounts = new uint256[](2);
        amounts[0] = amountIn;
        amounts[1] = (amountIn * rate) / 1e18;
    }

    function swapExactETHForTokensSupportingFeeOnTransferTokens(
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256
    ) external payable {
        require(path.length == 2 && path[0] == _weth && path[1] == _token, "path");
        uint256 out = (msg.value * swapRate) / 1e18;
        require(out >= amountOutMin, "slippage");
        MockERC20(_token).mint(to, out);
    }

    function addLiquidityETH(
        address token,
        uint256 amountTokenDesired,
        uint256 amountTokenMin,
        uint256 amountETHMin,
        address,
        uint256
    ) external payable returns (uint256 amountToken, uint256 amountETH, uint256 liquidity) {
        require(token == _token, "token");
        require(amountTokenDesired >= amountTokenMin && msg.value >= amountETHMin, "slippage");
        MockERC20(token).transferFrom(msg.sender, address(this), amountTokenDesired);
        return (amountTokenDesired, msg.value, msg.value);
    }
}
