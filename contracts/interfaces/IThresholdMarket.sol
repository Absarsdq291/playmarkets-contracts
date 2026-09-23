// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IMarket } from "./IMarket.sol";
import { IRandomNumberService } from "./IRandomNumberService.sol";

import { PositionState } from "../shared/Types.sol";

/**
 * @title IThresholdMarket
 * @author Playmarkets Team
 * @notice Interface for the threshold market contract.
 */
interface IThresholdMarket is IMarket {
    /* ========================== TYPES ========================== */

    /// @dev Represents the full position definition at the time it is opened.
    struct PositionData {
        /// @custom:member user Address of the user who opened the position.
        address user;
        /// @custom:member amount Amount used to open the position.
        uint256 amount;
        /// @custom:member line Line selected for the position.
        uint256 line;
        /// @custom:member expiryTime Expiration timestamp for the position.
        uint256 expiryTime;
        /// @custom:member requestId Oracle request identifier associated with this position.
        uint256 requestId;
        /// @custom:member closed Whether the position has been closed.
        bool closed;
    }

    /* ========================== EVENTS ========================== */

    /**
     * @dev Emitted when a user opens a threshold position.
     * @param positionId Unique position identifier.
     * @param user Address of the user opening the position.
     * @param amount Position amount.
     * @param line Line selected for the position.
     * @param requestId Oracle request identifier.
     * @param originalAmount Original amount.
     */
    event OpenPositionThreshold(
        bytes32 positionId,
        address indexed user,
        uint256 amount,
        uint256 line,
        uint256 requestId,
        uint256 originalAmount
    );

    /**
     * @dev Emitted when a threshold position is closed.
     * @param positionId Unique position identifier.
     * @param user Address of the user closing the position.
     * @param settlement Settlement from closing the position.
     * @param positionState Final state of the position.
     * @param normalizedRandomLine Normalized random line used for closure.
     * @param requestId Oracle request identifier.
     */
    event ClosePositionThreshold(
        bytes32 positionId,
        address indexed user,
        uint256 settlement,
        PositionState positionState,
        uint256 normalizedRandomLine,
        uint256 requestId
    );

    /**
     * @dev Emitted when a user reopens an expired threshold position.
     * @param replacementRequestId Replacement oracle request identifier.
     */
    event ReopenPositionThreshold(uint256 replacementRequestId);

    /**
     * @dev Emitted when the value of the minimum line is changed.
     * @param newMinLine Value of the new minimum line.
     * @param oldMinLine Value of the previous minimum line.
     */
    event UpdateMinLine(uint256 newMinLine, uint256 oldMinLine);

    /**
     * @dev Emitted when the value of the maximum line is changed.
     * @param newMaxLine Value of the new maximum line.
     * @param oldMaxLine Value of the previous maximum line.
     */
    event UpdateMaxLine(uint256 newMaxLine, uint256 oldMaxLine);

    /* ========================== ERRORS ========================== */

    /**
     * @dev Thrown when position line is outside the allowed range.
     */
    error LineOutOfRange();

    /**
     * @dev Thrown when a position has already been closed.
     */
    error PositionAlreadyClosed();

    /**
     * @dev Thrown when a referenced position does not exist.
     */
    error PositionNonexistent();

    /**
     * @dev Thrown when a position has not yet been closed.
     */
    error PositionNotClosed();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Opens a threshold position with a specified amount and line.
     * @param amount Position amount.
     * @param line Line selected for the position.
     */
    function openPositionThreshold(uint256 amount, uint256 line) external;

    /**
     * @notice Fulfills a threshold position using the provided randomness.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param requestId Oracle request identifier.
     * @param randomLine Randomness value used to close the position.
     */
    function fulfillRandomness(uint256 requestId, uint256 randomLine) external;

    /**
     * @notice Updates the value of the minimum line.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newMinLine` cannot be zero value.
     * - `newMinLine` cannot be equal to the existing minimum line value.
     *
     * @param newMinLine Value of the new minimum line.
     */
    function updateMinLine(uint256 newMinLine) external;

    /**
     * @notice Updates the value of the maximum line.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newMaxLine` cannot be zero value.
     * - `newMaxLine` cannot be equal to the existing maximum line value.
     *
     * @param newMaxLine Value of the new maximum line.
     */
    function updateMaxLine(uint256 newMaxLine) external;

    /**
     * @notice Updates the address of the default asset token.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newDefaultAsset` cannot be the zero address.
     * - `newDefaultAsset` cannot be equal to the existing default asset token address.
     *
     * @param newDefaultAsset Address of the new default asset token.
     */
    function updateDefaultAsset(IERC20 newDefaultAsset) external;

    /**
     * @notice Updates the address of the random number service contract.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newRandomNumberService` cannot be the zero address.
     * - `newRandomNumberService` cannot be equal to the existing random number service contract address.
     *
     * @param newRandomNumberService Address of the new random number service contract.
     */
    function updateRandomNumberService(IRandomNumberService newRandomNumberService) external;

    /**
     * @notice Updates the entry point contract address.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newEntryPoint` cannot be the zero address.
     * - `newEntryPoint` cannot be equal to the existing entry point contract address.
     *
     * @param newEntryPoint Address of the new entry point contract.
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external;

    /**
     * @notice Queries whether a threshold position is still active.
     *
     * NOTE: A threshold position is considered active when its amount is non-zero and it has not been closed. This is
     * the activity callback used by the entry point to track whether the position's exposure is still committed.
     *
     * @param positionId Unique identifier of the position to verify.
     * @return state Whether or not the position is active.
     */
    function isPositionActive(bytes32 positionId) external view returns (bool);

    /**
     * @notice Generates a unique position identifier.
     * @param user Address of the user placing the position.
     * @return positionId Generated unique position identifier.
     */
    function generatePositionId(address user) external pure returns (bytes32);

    /**
     * @notice Minimum allowed line for threshold positions.
     */
    function minLine() external view returns (uint256);

    /**
     * @notice Maximum allowed line for threshold positions.
     */
    function maxLine() external view returns (uint256);

    /**
     * @notice Position data associated with `positionId`.
     * @param positionId Unique identifier of the position.
     */
    function positionData(bytes32 positionId) external view returns (PositionData memory);

    /**
     * @notice Position identifier associated with `requestId`.
     * @param requestId Oracle request identifier.
     * @return positionId Associated position identifier.
     */
    function requestPositionMap(uint256 requestId) external view returns (bytes32 positionId);

    /**
     * @notice Address of the default asset token.
     */
    function defaultAsset() external view returns (address);

    /**
     * @notice Address of the random number service contract.
     */
    function randomNumberService() external view returns (address);

    /**
     * @notice Address of the entry point contract.
     */
    function entryPoint() external view returns (address);
}
