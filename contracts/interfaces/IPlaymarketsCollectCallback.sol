// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IPlaymarketsCollectCallback
 * @author Playmarkets Team
 * @notice Interface for contracts that receive fee transfer callbacks from protocol operators.
 * @dev Defines the callback invoked by an operator to pull fee assets from the implementing contract. Implementations
 * must transfer the requested assets back to the caller.
 */
interface IPlaymarketsCollectCallback {
    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Callback invoked by an operator to transfer fee assets from the implementing contract.
     *
     * Requirements:
     *
     * - the caller must be an operator.
     *
     * @param asset Asset to transfer.
     * @param assets Amount of assets to transfer.
     */
    function playmarketsCollectCallback(IERC20 asset, uint256 assets) external;
}
