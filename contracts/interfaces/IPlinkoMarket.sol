// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IMarket } from "./IMarket.sol";
import { IRandomNumberService } from "./IRandomNumberService.sol";

/**
 * @title IPlinkoMarket
 * @author Playmarkets Team
 * @notice Interface for the plinko market contract.
 */
interface IPlinkoMarket is IMarket {
    /* ========================== TYPES ========================== */

    /// @dev Represents a single bucket of the plinko multiplier table.
    struct Multiplier {
        /// @custom:member lowerLimit Lower bound of the bucket's roll domain (cdf).
        uint256 lowerLimit;
        /// @custom:member upperLimit Upper bound of the bucket's roll domain (cdf).
        uint256 upperLimit;
        /// @custom:member multiplier Payout multiplier for the bucket, scaled by the bucket scale.
        uint256 multiplier;
    }

    /**
     * @dev Struct representing an individual's plinko bet. A single VRF word backs every ball; per-ball rolls are
     * derived via seed expansion.
     */
    struct PlinkoBet {
        bool resolved;
        uint256 amount; // per-ball net stake after entry-point fees
        uint256 balls;
        uint256 risk;
        uint256 rows;
        uint256 requestId;
    }

    /* ========================== EVENTS ========================== */

    /**
     * @dev Emitted when a user places a plinko bet.
     * @param player Address of the bettor.
     * @param amountBeforeFees Per-ball bet amount before fees.
     * @param amountAfterFees Bet amount after fees.
     * @param fees Fee amount.
     * @param balls Number of balls.
     * @param risk Severity of risk.
     * @param rows Rows of multipliers.
     * @param requestId Backing VRF request id.
     */
    event PlinkoBetPlaced(
        address indexed player,
        uint256 amountBeforeFees,
        uint256 amountAfterFees,
        uint256 fees,
        uint256 balls,
        uint8 risk,
        uint8 rows,
        uint256 requestId
    );

    /**
     * @dev Emitted when a user's plinko bet is resolved.
     * @param player Address of the bettor.
     * @param amount Per-ball net stake.
     * @param totalBetAmount Net stake across every ball, i.e. `amount * balls`.
     * @param balls Number of balls.
     * @param risk Risk [1-3].
     * @param rows Number of rows.
     * @param requestId Request id associated with the backing VRF word.
     * @param payout Amount paid out.
     * @param totalMultiplierByBallRatio Mean per-ball multiplier, i.e. the sum of all per-ball multipliers divided
     * by `balls`. Integer division, so the exact sum is not recoverable from this alone; sum `inRangeMultipliers`
     * when the precise total is needed, which is what `payout` is derived from.
     * @param inRangeMultipliers Multiplier for each ball.
     * @param bucketCounts Number of balls that landed in each bucket, indexed by the bucket's position in
     * the (risk, rows) multiplier table. Length equals that table's length, so it sums to `balls`.
     * Multipliers alone cannot identify a bucket — symmetric tables repeat the same value on both edges —
     * so this is the only way to recover the landing distribution off-chain.
     */
    event PlinkoBetResolved(
        address indexed player,
        uint256 amount,
        uint256 totalBetAmount,
        uint256 balls,
        uint256 risk,
        uint256 rows,
        uint256 requestId,
        uint256 payout,
        uint256 totalMultiplierByBallRatio,
        uint256[] inRangeMultipliers,
        uint256[] bucketCounts
    );

    /* ========================== ERRORS ========================== */

    /**
     * @dev Thrown when the bet parameters (balls, risk, rows) are out of range.
     */
    error InvalidBetParameters();

    /**
     * @dev Thrown when resolving a request that has no associated bet.
     */
    error NoActiveBet();

    /**
     * @dev Thrown when a bet has already been resolved.
     */
    error BetAlreadyResolved();

    /**
     * @dev Thrown when placing a bet while an unresolved bet is still active.
     */
    error UnresolvedBetStillActive();

    /**
     * @dev Thrown when array arguments have mismatched lengths.
     */
    error LengthMismatch();

    /**
     * @dev Thrown when a multiplier table is empty, non-contiguous, or does not cover the roll domain.
     */
    error InvalidMultiplierTable();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Places a plinko bet.
     * @dev A single VRF word is requested; per-ball outcomes are derived via seed expansion in the callback.
     * @param amount Per-ball bet amount.
     * @param balls Number of balls (1–100).
     * @param risk Risk [1-3].
     * @param rows Number of rows [8-16].
     */
    function placePlinkoBet(uint256 amount, uint32 balls, uint8 risk, uint8 rows) external;

    /**
     * @notice Callback used by the RNG service to resolve a plinko bet.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @dev A single random word seeds the outcome of every ball via seed expansion.
     * @param requestId Id of the request.
     * @param randomNumber Random result from the VRF coordinator.
     */
    function fulfillPlinkoRandomness(uint256 requestId, uint256 randomNumber) external;

    /**
     * @notice Stores the multiplier tables for the plinko game, replacing any existing table for the
     * same (risk, rows) pair.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     *
     * @dev Each table must be a contiguous, gapless CDF covering exactly [0, bucket scale): the first
     * bucket starts at 0, each bucket follows the previous with no gap or overlap, and the last bucket
     * ends at bucket scale - 1. This guarantees every roll lands in exactly one bucket.
     * @param risk Risk level [1-3].
     * @param rowCounts Number of rows.
     * @param multipliersList Multiplier object data.
     */
    function setAllMultipliers(
        uint256 risk,
        uint256[] calldata rowCounts,
        Multiplier[][] calldata multipliersList
    ) external;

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
     * @notice Returns whether the player's bet is still active (unresolved).
     * @dev Used by the entry point as the queued market's liveness callback.
     * @param player Address of the bettor.
     * @return active Whether or not the player has an active bet.
     */
    function isActive(address player) external view returns (bool active);

    /**
     * @notice Returns the multiplier table for a given risk and row count.
     * @param risk Risk level [1-3].
     * @param rows Number of rows.
     * @return multipliers Multiplier table for the given (risk, rows) pair.
     */
    function getMultipliers(uint256 risk, uint256 rows) external view returns (Multiplier[] memory multipliers);

    /**
     * @notice Address of the default asset token.
     */
    function defaultAsset() external view returns (address);

    /**
     * @notice Address of the entry point contract.
     */
    function entryPoint() external view returns (address);

    /**
     * @notice Address of the random number service contract.
     */
    function randomNumberService() external view returns (address);

    /**
     * @notice Returns the pending plinko bet for a given player.
     * @param player Address to query.
     * @return resolved Whether the bet has been resolved.
     * @return amount Per-ball net stake after entry-point fees.
     * @return balls Number of balls.
     * @return risk Risk level of the bet.
     * @return rows Rows of multipliers used by the bet.
     * @return requestId Backing VRF request id.
     */
    function plinkoPendingBets(
        address player
    )
        external
        view
        returns (bool resolved, uint256 amount, uint256 balls, uint256 risk, uint256 rows, uint256 requestId);
}
