// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { EnumerableQueue } from "../libraries/EnumerableQueue.sol";
import { PositionState } from "../shared/Types.sol";

import { IConduit } from "./IConduit.sol";
import { IPlaymarketsCollectCallback } from "./IPlaymarketsCollectCallback.sol";
import { IReservoir } from "./IReservoir.sol";

/**
 * @title IEntryPoint
 * @author Playmarkets Team
 * @notice Interface for the entry point contract.
 */
interface IEntryPoint is IPlaymarketsCollectCallback {
    /* ========================== TYPES ========================== */

    /// @dev Represents snapshot of committed assets and worst-case payout exposure for a queued market entry.
    struct Entry {
        /// @custom:member assets Total assets committed to the entry.
        uint256 assets;
        /// @custom:member exposure Worst-case payout obligation locked for this entry.
        uint256 exposure;
    }

    /// @dev Represents the fee distribution when opening a position.
    struct FeeBps {
        /// @custom:member conduitFeeBps Basis points fee sent to the conduit for buyback and burn.
        uint256 conduitFeeBps;
        /// @custom:member reservoirFeeBps Basis points fee sent to the reservoir for liquidity rewards.
        uint256 reservoirFeeBps;
        /// @custom:member payoffFeeBps Basis points fee sent to the protocol itself for payoff distribution.
        uint256 payoffFeeBps;
    }

    /* ========================== EVENTS ========================== */

    /**
     * @dev Emitted when the value of the maximum position total assets divisor is changed.
     * @param newMaxPositionTotalAssetsDivisor Value of the new maximum position total assets divisor.
     * @param oldMaxPositionTotalAssetsDivisor Value of the previous maximum position total assets divisor.
     */
    event UpdateMaxPositionTotalAssetsDivisor(
        uint256 newMaxPositionTotalAssetsDivisor,
        uint256 oldMaxPositionTotalAssetsDivisor
    );

    /**
     * @dev Emitted when the address of the reservoir contract is changed.
     * @param newReservoir Address of the new reservoir contract.
     * @param oldReservoir Address of the previous reservoir contract.
     */
    event UpdateReservoir(address newReservoir, address oldReservoir);

    /**
     * @dev Emitted when the maximum exposure bps for a market is changed.
     * @param market Market that was updated.
     * @param newMaxExposureBps Value of the new maximum exposure bps.
     * @param oldMaxExposureBps Value of the previous maximum exposure bps.
     */
    event UpdateMaxExposureBps(address market, uint256 newMaxExposureBps, uint256 oldMaxExposureBps);

    /**
     * @dev Emitted when the values of fees for a market are changed.
     * @param market Market that was updated.
     * @param newFeeBps Values of the new fees.
     * @param oldFeeBps Values of the previous fees.
     */
    event UpdateFeeBps(address market, FeeBps newFeeBps, FeeBps oldFeeBps);

    /* ========================== ERRORS ========================== */

    /**
     * @dev Thrown when the amount used to open a position is insufficient.
     */
    error PositionInsufficient();

    /**
     * @dev Thrown when total fee in basis points exceeds the maximum limit.
     */
    error ExceededMaxTotalFeeBps();

    /**
     * @dev Thrown when the maximum exposure bps is under the allowed minimum.
     */
    error InsufficientMaxExposureBps();

    /**
     * @dev Thrown when maximum exposure bps is zero but fees are non-zero during market configuration.
     */
    error InvalidMarketConfiguration();

    /**
     * @dev Thrown when attempting to remove a market that has not been previously configured.
     */
    error RemovingUnconfiguredMarket();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Performs queue cleanup by removing all stale items across all markets.
     *
     * NOTE: This function is unbounded and will clean all stale items it finds. Can be called by anyone to help
     * maintain queue health, though it is primarily designed to be called opportunistically during normal market
     * operations.
     */
    function cleanQueue() external;

    /**
     * @notice Processes a market entry by validating the position amount, deducting fees, and queuing the activity.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     * - `assets` must be greater than or equal to the minimum position amount.
     *
     * @param asset Asset used for the entry.
     * @param from Address from where the funds will be transferred.
     * @param assets Amount of assets to enter with.
     * @param iterations Number of iterations to apply.
     * @param marketId Encoded market identifier used for queue tracking.
     * @return singleAssets Assets after fee deduction for a single iteration.
     * @return totalAssets Assets committed across all iterations.
     * @return originalAssets Assets out of which assets for a single iteration were derived.
     */
    function enter(
        IERC20 asset,
        address from,
        uint256 assets,
        uint256 iterations,
        bytes memory marketId
    ) external returns (uint256, uint256, uint256);

    /**
     * @notice Settles the position for the given participant.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param asset Asset used for settlement.
     * @param participant Address of the participant receiving the settlement.
     * @param positionState Final outcome of the closed position.
     * @param settlement Amount to settle to the participant.
     */
    function settle(IERC20 asset, address participant, PositionState positionState, uint256 settlement) external;

    /**
     * @notice Restores principal to the reservoir and releases the position's locked exposure.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param asset Asset associated with the entry.
     * @param marketId Encoded market identifier used for queue tracking.
     */
    function restore(IERC20 asset, bytes memory marketId) external;

    /**
     * @notice Finalizes a market entry by removing it from the activity queue.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param marketId Encoded market identifier used for queue tracking.
     */
    function dequeue(bytes memory marketId) external;

    /**
     * @notice Finalizes a market entry and distributes settlement to a participant in a single operation.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param asset Asset used for the operation.
     * @param participant Address of the participant receiving the settlement.
     * @param positionState Final outcome of the closed position.
     * @param settlement Amount to distribute.
     * @param marketId Encoded market identifier used for queue tracking.
     */
    function exit(
        IERC20 asset,
        address participant,
        PositionState positionState,
        uint256 settlement,
        bytes memory marketId
    ) external;

    /**
     * @notice Updates the value of the maximum position total assets divisor.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newMaxPositionTotalAssetsDivisor` cannot be zero value.
     * - `newMaxPositionTotalAssetsDivisor` cannot be equal to the existing value.
     *
     * @param newMaxPositionTotalAssetsDivisor Value of the new maximum position total assets divisor.
     */
    function updateMaxPositionTotalAssetsDivisor(uint256 newMaxPositionTotalAssetsDivisor) external;

    /**
     * @notice Updates the conduit contract address.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newConduit` cannot be the zero address.
     * - `newConduit` cannot be equal to the existing conduit contract address.
     *
     * @param newConduit Address of the new conduit contract.
     */
    function updateConduit(IConduit newConduit) external;

    /**
     * @notice Updates the reservoir contract address.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newReservoir` cannot be the zero address.
     * - `newReservoir` cannot be equal to the existing reservoir contract address.
     *
     * @param newReservoir Address of the new reservoir contract.
     */
    function updateReservoir(IReservoir newReservoir) external;

    /**
     * @notice Updates the maximum exposure bps for a market.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newMaxExposureBps` cannot be less than basis points.
     * - `newMaxExposureBps` cannot be equal to the existing maximum exposure bps.
     *
     * @param market Address of the market contract.
     * @param newMaxExposureBps Value of the new maximum exposure bps.
     */
    function updateMaxExposureBps(address market, uint256 newMaxExposureBps) external;

    /**
     * @notice Updates the values of fees for a market.
     *
     * NOTE: To remove fees, pass all values as zero.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newFeeBps` values totaled cannot be greater than the maximum allowed total fee value.
     * - `newFeeBps` values cannot be equal to the existing fee values.
     *
     * @param market Address of the market contract.
     * @param newFeeBps Values of the new fees.
     */
    function updateFeeBps(address market, FeeBps memory newFeeBps) external;

    /**
     * @notice Configures a market by granting it authority and setting its maximum exposure bps and fees in a single
     * operation.
     * @dev Passing both `newMaxExposureBps` and all `newFeeBps` fields as zero removes the market entirely by revoking
     * its authority and deleting its configuration. Fees may be set to zero independently of exposure.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newMaxExposureBps` cannot be zero if any `newFeeBps` field is non-zero.
     * - `newMaxExposureBps` cannot be less than basis points if it is non-zero.
     * - `newFeeBps` values totaled cannot be greater than the maximum allowed total fee value.
     * - if both are zero, market must have been previously configured.
     *
     * @param market Address of the market contract.
     * @param newMaxExposureBps Value of the new maximum exposure bps.
     * @param newFeeBps Values of the new fees.
     */
    function configureMarket(address market, uint256 newMaxExposureBps, FeeBps memory newFeeBps) external;

    /**
     * @notice Gets the item in the activity queue at the given index.
     *
     * NOTE: Accepts the actual index and not index plus one as is returned by {getActivityIndex}.
     *
     * @param index Index of the item in the activity queue.
     * @return activity Activity at the given index.
     */
    function getActivity(uint256 index) external view returns (EnumerableQueue.Item memory);

    /**
     * @notice Gets the items in the activity queue.
     * @return activityQueue Array of queue items.
     */
    function getActivityQueue() external view returns (EnumerableQueue.Item[] memory);

    /**
     * @notice Gets the number of items in the activity queue.
     * @return activityQueueLength Number of queue items.
     */
    function getActivityQueueLength() external view returns (uint256);

    /**
     * @notice Gets the index plus one of the item with the given queue identifier.
     *
     * NOTE: Returns zero if item with `queueId` is not in the queue.
     *
     * @param queueId Unique queue identifier.
     * @return indexPlusOne Index plus one of the item in the activity queue.
     */
    function getActivityIndex(bytes32 queueId) external view returns (uint256);

    /**
     * @notice Checks if the item with `queueId` exists in the activity queue and is not expired.
     *
     * @param queueId Unique queue identifier.
     * @return queued Whether the item is in the queue and not expired.
     */
    function isActivityQueued(bytes32 queueId) external view returns (bool);

    /**
     * @notice Checks if any activities from the given array are still queued and active.
     *
     * See {isActivityQueued}.
     *
     * NOTE: Returns immediately upon finding the first active item and returns an empty struct if none were found.
     *
     * @param activities Array of activity queue data to check.
     * @return anyActive Whether any of the activities are still active in the queue.
     * @return firstActive First active item found.
     */
    function areActivitiesQueued(
        EnumerableQueue.Item[] memory activities
    ) external view returns (bool, EnumerableQueue.Item memory);

    /**
     * @notice Filters the items in the activity queue.
     *
     * NOTE: This function performs double iteration and is gas-intensive. This is expected behavior. This function does
     * not modify storage. Stale items remain in the queue and are simply not returned in the filtered result. The
     * filtration logic utilized is from each market's own callback.
     *
     * @return filteredQueue Array of active queue items.
     */
    function filteredActivityQueue() external view returns (EnumerableQueue.Item[] memory);

    /**
     * @notice Minimum position amount for the given asset.
     * @param asset Asset to query.
     * @return minPosition Minimum position amount.
     */
    function minPosition(IERC20 asset) external view returns (uint256);

    /**
     * @notice Maximum position amount for the given asset.
     * @param asset Asset to query.
     * @return maxPosition Maximum position amount.
     */
    function maxPosition(IERC20 asset) external view returns (uint256);

    /**
     * @notice Generates a unique queue identifier from item queue data.
     * @param item Item queue data.
     * @return queueId Generated unique queue identifier.
     */
    function generateQueueId(EnumerableQueue.Item memory item) external pure returns (bytes32);

    /**
     * @notice Generates a unique queue identifier from a market address and market identifier.
     * @param market Address of the market contract.
     * @param marketId Encoded market identifier.
     * @return queueId Generated unique queue identifier.
     */
    function generateQueueId(address market, bytes memory marketId) external pure returns (bytes32);

    /**
     * @notice Divisor used to calculate the maximum position amount.
     */
    function maxPositionTotalAssetsDivisor() external view returns (uint256);

    /**
     * @notice Total worst-case payout obligation currently locked across all active, unfinalized positions.
     */
    function activeExposure() external view returns (uint256);

    /**
     * @notice Current payoff balance.
     */
    function payoff() external view returns (uint256);

    /**
     * @notice Address of the conduit contract.
     */
    function conduit() external view returns (IConduit);

    /**
     * @notice Address of the reservoir contract.
     */
    function reservoir() external view returns (IReservoir);

    /**
     * @notice Maximum payout multiplier in basis points for a market.
     * @dev Used to calculate the worst-case exposure locked when a position is opened.
     * @param market Address of the market contract.
     * @return maxExposureBps Maximum exposure in basis points.
     */
    function maxExposureBps(address market) external view returns (uint256);

    /**
     * @notice Fee distribution in basis points for opening positions across markets.
     * @param market Address of the market contract.
     * @return feeBps Basis points fees.
     */
    function feeBps(address market) external view returns (FeeBps memory);

    /**
     * @notice Exposure snapshot recorded at the time of entry for a queued position.
     * @param queueId Unique queue identifier.
     * @return entry Associated entry exposure snapshot.
     */
    function entryExposure(bytes32 queueId) external view returns (Entry memory);
}
