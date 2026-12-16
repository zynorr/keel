// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPortalTypes} from "../../flap/IPortal.sol";

/// @notice Minimal Portal lens surface used by Keel to detect graduation.
/// @dev `IPortal.getTokenV8Safe` is the forward-compatible state getter documented by Flap.
interface IPortalLensLike {
    function getTokenV8Safe(address token) external view returns (IPortalTypes.TokenStateV8Safe memory state);
}
