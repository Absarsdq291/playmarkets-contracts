// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IPlaymarketsEnterCallback
 * @author Playmarkets Team
 * @notice Interface for market contracts that interact with the protocol through the entry point.
 * @dev Defines the callback invoked by the entry point during position entry to transfer assets from the market
 * contract. All market implementations must implement this interface to participate in the protocol.
 */
interface IPlaymarketsEnterCallback {
    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Callback invoked by the entry point to transfer assets from the market during position entry.
     *
     * Requirements:
     *
     * - the caller must be an operator.
     *
     * @param asset Asset to transfer.
     * @param from Address from where the funds will be transferred.
     * @param assets Amount of assets per iteration.
     * @param iterations Number of iterations.
     */
    function playmarketsEnterCallback(IERC20 asset, address from, uint256 assets, uint256 iterations) external;

    /**
     * @notice Same as `playmarketsEnterCallback`, under the name the v1 entry point calls.
     * @param asset Asset to transfer.
     * @param from Address from where the funds will be transferred.
     * @param assets Amount of assets per iteration.
     * @param iterations Number of iterations.
     */
    function rainEnterCallback(IERC20 asset, address from, uint256 assets, uint256 iterations) external;
}
