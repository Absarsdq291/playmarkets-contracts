// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IAccessControl } from "@openzeppelin/contracts/access/IAccessControl.sol";

import { IPlaymarketsEnterCallback } from "./IPlaymarketsEnterCallback.sol";

/**
 * @title IMarket
 * @author Playmarkets Team
 * @notice Generic interface for all markets.
 */
interface IMarket is IPlaymarketsEnterCallback, IAccessControl {
    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice See {PausableUpgradeable-_pause}.
     *
     * Requirements:
     *
     * - the caller must be an owner or caller.
     */
    function pause() external;

    /**
     * @notice See {PausableUpgradeable-_unpause}.
     *
     * Requirements:
     *
     * - the caller must be an owner or caller.
     */
    function unpause() external;
}
