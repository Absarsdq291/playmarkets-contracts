// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { IERC20Metadata } from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import { AccessControlUpgradeable } from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

import { IConduit } from "../interfaces/IConduit.sol";
import { IEntryPoint, IPlaymarketsCollectCallback } from "../interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "../interfaces/IPlaymarketsEnterCallback.sol";
import { IReservoir } from "../interfaces/IReservoir.sol";
import { EnumerableQueue } from "../libraries/EnumerableQueue.sol";
import { _AUTHORITY_ROLE, _OPERATOR_ROLE, _OWNER_ROLE } from "../shared/Constants.sol";
import { InvalidAddress, InvalidAmount, InvalidAssignment } from "../shared/Errors.sol";
import { UpdateConduit } from "../shared/Events.sol";
import { _revert } from "../shared/Globals.sol";
import { PositionState } from "../shared/Types.sol";

/**
 * @title EntryPoint
 * @author Playmarkets Team
 * @notice The sole point of interaction between external consumers and the protocol.
 * @dev All market contracts and external callers interact with the protocol exclusively through this contract. It
 * manages position entry and exit, fee processing and distribution, settlement payouts, and an activity queue backed by
 * {EnumerableQueue} that tracks ongoing markets and positions. Neither the reservoir nor the conduit are accessed
 * directly by external contracts. Includes opportunistic queue cleanup to maintain health without dedicated
 * maintenance operations.
 */
contract EntryPoint is IEntryPoint, AccessControlUpgradeable, UUPSUpgradeable {
    using SafeERC20 for IERC20;
    using EnumerableQueue for EnumerableQueue.Queue;

    /* ========================== STATE VARIABLES ========================== */

    /// @dev Basis points, i.e. 1e4.
    uint256 private constant _BASIS_POINTS = 10_000;

    /// @dev Maximum allowed total fee in basis points.
    uint256 private constant _MAX_TOTAL_FEE_BPS = 500;

    /* ========================== ERC7201 STORAGE ========================== */

    /// @custom:storage-location erc7201:playmarkets.storage.EntryPoint
    struct EntryPointStorage {
        uint256 _maxPositionTotalAssetsDivisor;
        uint256 _activeExposure;
        uint256 _payoff;
        IConduit _conduit;
        IReservoir _reservoir;
        EnumerableQueue.Queue _activityQueue;
        mapping(address market => uint256 maxExposureBps) _maxExposureBps;
        mapping(address market => FeeBps feeBps) _feeBps;
        mapping(bytes32 queueId => Entry entry) _entryExposure;
    }

    // keccak256(abi.encode(uint256(keccak256("playmarkets.storage.EntryPoint")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant EntryPointStorageLocation =
        0xf3d3ab96497a977966c698a72456ffb2fb4e8ad90c172683d9c0bc56b0996e00;

    function _getEntryPointStorage() private pure returns (EntryPointStorage storage $) {
        assembly {
            $.slot := EntryPointStorageLocation
        }
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function maxPositionTotalAssetsDivisor() public view returns (uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._maxPositionTotalAssetsDivisor;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function activeExposure() public view returns (uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._activeExposure;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function payoff() public view returns (uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._payoff;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function conduit() public view returns (IConduit) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._conduit;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function reservoir() public view returns (IReservoir) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._reservoir;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function maxExposureBps(address market) public view returns (uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._maxExposureBps[market];
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function feeBps(address market) public view returns (FeeBps memory) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._feeBps[market];
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function entryExposure(bytes32 queueId) public view returns (Entry memory) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._entryExposure[queueId];
    }

    /* ========================== CONSTRUCTOR ========================== */

    /**
     * @dev Disables initializers for the implementation.
     * @custom:oz-upgrades-unsafe-allow constructor
     */
    constructor() {
        _disableInitializers();
    }

    /* ========================== INITIALIZE ========================== */

    /**
     * @notice Initializes parent contracts, roles, and storage.
     * @param initialOwner_ Address to which ownership will be initially granted.
     * @param maxPositionTotalAssetsDivisor_ Divisor used to calculate the maximum position amount.
     * @param conduit_ Address of the conduit contract.
     * @param reservoir_ Address of the reservoir contract.
     */
    function initialize(
        address initialOwner_,
        uint256 maxPositionTotalAssetsDivisor_,
        IConduit conduit_,
        IReservoir reservoir_
    ) external initializer {
        __AccessControl_init();
        __UUPSUpgradeable_init();

        if (initialOwner_ == address(0)) {
            _revert(InvalidAddress.selector);
        }

        _setRoleAdmin(_AUTHORITY_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OPERATOR_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);

        _grantRole(_OPERATOR_ROLE, address(conduit_));
        _grantRole(_OPERATOR_ROLE, address(reservoir_));
        _grantRole(_OWNER_ROLE, initialOwner_);

        _updateMaxPositionTotalAssetsDivisor(maxPositionTotalAssetsDivisor_);
        _updateConduit(conduit_);
        _updateReservoir(reservoir_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IEntryPoint
     */
    function cleanQueue() external {
        _cleanQueue(address(0));
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function enter(
        IERC20 asset,
        address from,
        uint256 assets,
        uint256 iterations,
        bytes memory marketId
    ) external onlyRole(_AUTHORITY_ROLE) returns (uint256, uint256, uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (assets < minPosition(asset)) {
            _revert(PositionInsufficient.selector);
        }

        uint256 cachedMaxPosition = maxPosition(asset);

        if (assets > cachedMaxPosition) {
            assets = cachedMaxPosition;
        }

        IPlaymarketsEnterCallback(msg.sender).playmarketsEnterCallback(asset, from, assets, iterations);

        (uint256 singleAssets, uint256 totalAssets) = _processFees(msg.sender, asset, assets, iterations);
        bytes32 queueId = generateQueueId(msg.sender, marketId);

        unchecked {
            uint256 marketExposure = (totalAssets * $._maxExposureBps[msg.sender]) / _BASIS_POINTS;

            $._entryExposure[queueId].assets += totalAssets;
            $._entryExposure[queueId].exposure += marketExposure;
            $._activeExposure += marketExposure;
        }

        _cleanQueue(msg.sender);

        $._activityQueue.add(msg.sender, marketId);

        return (singleAssets, totalAssets, assets);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function settle(
        IERC20 asset,
        address participant,
        PositionState positionState,
        uint256 settlement
    ) external onlyRole(_AUTHORITY_ROLE) {
        _settle(asset, participant, positionState, settlement);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function restore(IERC20 asset, bytes memory marketId) external onlyRole(_AUTHORITY_ROLE) {
        _restore(asset, marketId);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function dequeue(bytes memory marketId) external onlyRole(_AUTHORITY_ROLE) {
        _dequeue(marketId);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function exit(
        IERC20 asset,
        address participant,
        PositionState positionState,
        uint256 settlement,
        bytes memory marketId
    ) external onlyRole(_AUTHORITY_ROLE) {
        _settle(asset, participant, positionState, settlement);
        _restore(asset, marketId);
        _dequeue(marketId);
    }

    /**
     * @inheritdoc IPlaymarketsCollectCallback
     */
    function playmarketsCollectCallback(IERC20 asset, uint256 assets) external onlyRole(_OPERATOR_ROLE) {
        asset.safeTransfer(msg.sender, assets);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function updateMaxPositionTotalAssetsDivisor(
        uint256 newMaxPositionTotalAssetsDivisor
    ) external onlyRole(_OWNER_ROLE) {
        _updateMaxPositionTotalAssetsDivisor(newMaxPositionTotalAssetsDivisor);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function updateConduit(IConduit newConduit) external onlyRole(_OWNER_ROLE) {
        _updateConduit(newConduit);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function updateReservoir(IReservoir newReservoir) external onlyRole(_OWNER_ROLE) {
        _updateReservoir(newReservoir);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function updateMaxExposureBps(address market, uint256 newMaxExposureBps) external onlyRole(_OWNER_ROLE) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (newMaxExposureBps == $._maxExposureBps[market]) {
            _revert(InvalidAssignment.selector);
        }

        _updateMaxExposureBps(market, newMaxExposureBps);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function updateFeeBps(address market, FeeBps memory newFeeBps) external onlyRole(_OWNER_ROLE) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        FeeBps memory oldFeeBps = $._feeBps[market];

        if (
            newFeeBps.conduitFeeBps == oldFeeBps.conduitFeeBps &&
            newFeeBps.reservoirFeeBps == oldFeeBps.reservoirFeeBps &&
            newFeeBps.payoffFeeBps == oldFeeBps.payoffFeeBps
        ) {
            _revert(InvalidAssignment.selector);
        }

        _updateFeeBps(market, newFeeBps);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function configureMarket(
        address market,
        uint256 newMaxExposureBps,
        FeeBps memory newFeeBps
    ) external onlyRole(_OWNER_ROLE) {
        uint256 newTotalFeeBps;

        unchecked {
            newTotalFeeBps = newFeeBps.conduitFeeBps + newFeeBps.reservoirFeeBps + newFeeBps.payoffFeeBps;
        }

        bool isInvalid = newMaxExposureBps == 0 && newTotalFeeBps != 0;
        bool isRemoval = newMaxExposureBps == 0 && newTotalFeeBps == 0;

        if (isInvalid) {
            _revert(InvalidMarketConfiguration.selector);
        }

        if (isRemoval) {
            _removeMarket(market);
        } else {
            _grantRole(_AUTHORITY_ROLE, market);
            _updateMaxExposureBps(market, newMaxExposureBps);
            _updateFeeBps(market, newFeeBps);
        }
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function areActivitiesQueued(
        EnumerableQueue.Item[] memory activities
    ) external view returns (bool, EnumerableQueue.Item memory) {
        uint256 activitiesLength = activities.length;

        for (uint256 i; i < activitiesLength; ) {
            bytes32 queueId = generateQueueId(activities[i]);

            if (isActivityQueued(queueId)) {
                return (true, activities[i]);
            }

            unchecked {
                ++i;
            }
        }

        return (false, EnumerableQueue.Item(address(0), ""));
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function filteredActivityQueue() external view returns (EnumerableQueue.Item[] memory) {
        EnumerableQueue.Item[] memory queueItems = getActivityQueue();
        uint256[] memory activeIndexes = new uint256[](queueItems.length);

        uint256 activeCount;

        for (uint256 i; i < queueItems.length; ) {
            EnumerableQueue.Item memory item = queueItems[i];

            if (_isItemActive(item)) {
                activeIndexes[activeCount] = i;

                unchecked {
                    ++activeCount;
                }
            }

            unchecked {
                ++i;
            }
        }

        EnumerableQueue.Item[] memory filteredQueue = new EnumerableQueue.Item[](activeCount);

        for (uint256 i; i < activeCount; ) {
            filteredQueue[i] = queueItems[activeIndexes[i]];

            unchecked {
                ++i;
            }
        }

        return filteredQueue;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function getActivity(uint256 index) public view returns (EnumerableQueue.Item memory) {
        return _activityQueue().items[index];
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function getActivityQueue() public view returns (EnumerableQueue.Item[] memory) {
        return _activityQueue().items;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function getActivityQueueLength() public view returns (uint256) {
        return _activityQueue().items.length;
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function getActivityIndex(bytes32 queueId) public view returns (uint256) {
        return _activityQueue().indexOf[queueId];
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function isActivityQueued(bytes32 queueId) public view returns (bool) {
        uint256 indexPlusOne = getActivityIndex(queueId);

        if (indexPlusOne == 0) {
            return false;
        }

        uint256 index;

        unchecked {
            index = indexPlusOne - 1;
        }

        EnumerableQueue.Item memory item = getActivity(index);

        return _isItemActive(item);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function minPosition(IERC20 asset) public view returns (uint256) {
        uint256 decimals = IERC20Metadata(address(asset)).decimals();

        if (decimals == 6) {
            return 1e5;
        }

        unchecked {
            return 10 ** decimals;
        }
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function maxPosition(IERC20 asset) public view returns (uint256) {
        uint256 maxPositionDividend;

        unchecked {
            maxPositionDividend = reservoir().totalAssets(asset) - reservoir().totalFees(asset) - activeExposure();
        }

        return maxPositionDividend / maxPositionTotalAssetsDivisor();
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function generateQueueId(EnumerableQueue.Item memory item) public pure returns (bytes32) {
        return EnumerableQueue.generateQueueId(item);
    }

    /**
     * @inheritdoc IEntryPoint
     */
    function generateQueueId(address market, bytes memory marketId) public pure returns (bytes32) {
        return EnumerableQueue.generateQueueId(EnumerableQueue.Item({ market: market, marketId: marketId }));
    }

    /**
     * @inheritdoc UUPSUpgradeable
     * @dev Overridden to add validations.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newImplementation` cannot be the zero address.
     *
     * @param newImplementation Address of the new implementation contract.
     */
    function _authorizeUpgrade(address newImplementation) internal view override onlyRole(_OWNER_ROLE) {
        if (newImplementation == address(0)) {
            _revert(InvalidAddress.selector);
        }
    }

    /**
     * @dev Performs queue cleanup by removing stale items from all markets except the excluded market.
     *
     * NOTE: Use `address(0)` to clean all types. This function is unbounded and will clean all stale items it finds. It
     * is designed to be called opportunistically during normal market operations to distribute cleanup costs across
     * users. The cleanup logic utilized is from each market's own callback.
     *
     * @param excludeMarket Market address to exclude from cleanup.
     */
    function _cleanQueue(address excludeMarket) private {
        EnumerableQueue.Item[] memory queueItems = getActivityQueue();

        for (uint256 i = queueItems.length; i > 0; ) {
            unchecked {
                --i;
            }

            EnumerableQueue.Item memory item = queueItems[i];

            if (item.market == excludeMarket) {
                continue;
            }

            if (!_isItemActive(item)) {
                bytes32 queueId = generateQueueId(item);

                _activityQueue().removeAtIndex(i, queueId);
            }
        }
    }

    /**
     * @dev Implements {settle} logic.
     * @param asset Asset used for settlement.
     * @param participant Address of the participant receiving the settlement.
     * @param positionState Final outcome of the closed position.
     * @param settlement Amount to settle to the participant.
     */
    function _settle(IERC20 asset, address participant, PositionState positionState, uint256 settlement) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (positionState == PositionState.PROFIT) {
            $._reservoir.disburse(asset, settlement, participant);
        } else if (positionState == PositionState.PAYOFF) {
            uint256 cachedPayoff = $._payoff;

            $._payoff = 0;

            asset.safeTransfer(participant, cachedPayoff);
        }
    }

    /**
     * @dev Implements {restore} logic.
     * @param asset Asset associated with the entry.
     * @param marketId Encoded market identifier used for queue tracking.
     */
    function _restore(IERC20 asset, bytes memory marketId) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        bytes32 queueId = generateQueueId(msg.sender, marketId);
        Entry memory entry = $._entryExposure[queueId];

        delete $._entryExposure[queueId];

        unchecked {
            $._reservoir.absorb(asset, entry.assets, IReservoir.AbsorptionCause.RETURN);

            $._activeExposure -= entry.exposure;
        }
    }

    /**
     * @dev Implements {dequeue} logic.
     * @param marketId Encoded market identifier used for queue tracking.
     */
    function _dequeue(bytes memory marketId) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        _cleanQueue(msg.sender);

        $._activityQueue.remove(msg.sender, marketId);
    }

    /**
     * @dev Processes fee deductions for a market entry and distributes them to the conduit, reservoir, and payoff.
     * @param market Address of the market contract.
     * @param asset Asset used for fee processing.
     * @param assets Amount of assets before fee deduction.
     * @param iterations Number of iterations to apply.
     * @return singleAssets Assets after fee deduction for a single iteration.
     * @return totalAssets Assets committed across all iterations.
     */
    function _processFees(
        address market,
        IERC20 asset,
        uint256 assets,
        uint256 iterations
    ) private returns (uint256, uint256) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        FeeBps memory fees = $._feeBps[market];

        uint256 conduitFee;
        uint256 reservoirFee;
        uint256 payoffFee;
        uint256 singleAssets;

        unchecked {
            uint256 totalFeeBps = fees.conduitFeeBps + fees.reservoirFeeBps + fees.payoffFeeBps;
            uint256 totalFee = (assets * totalFeeBps) / _BASIS_POINTS;
            singleAssets = assets - totalFee;

            conduitFee = (assets * fees.conduitFeeBps) / _BASIS_POINTS;
            reservoirFee = (assets * fees.reservoirFeeBps) / _BASIS_POINTS;
            payoffFee = totalFee - conduitFee - reservoirFee;
        }

        uint256 totalAssets = singleAssets;

        if (iterations > 1) {
            unchecked {
                conduitFee *= iterations;
                reservoirFee *= iterations;
                payoffFee *= iterations;
                totalAssets *= iterations;
            }
        }

        if (conduitFee > 0) {
            $._conduit.accept(asset, conduitFee);
        }

        if (reservoirFee > 0) {
            $._reservoir.absorb(asset, reservoirFee, IReservoir.AbsorptionCause.FEE);
        }

        if (payoffFee > 0) {
            unchecked {
                $._payoff += payoffFee;
            }
        }

        return (singleAssets, totalAssets);
    }

    /**
     * @dev Implements {updateMaxPositionTotalAssetsDivisor} logic.
     * @param newMaxPositionTotalAssetsDivisor Value of the new maximum position total assets divisor.
     */
    function _updateMaxPositionTotalAssetsDivisor(uint256 newMaxPositionTotalAssetsDivisor) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (newMaxPositionTotalAssetsDivisor == 0) {
            _revert(InvalidAmount.selector);
        }

        uint256 oldMaxPositionTotalAssetsDivisor = $._maxPositionTotalAssetsDivisor;

        if (newMaxPositionTotalAssetsDivisor == oldMaxPositionTotalAssetsDivisor) {
            _revert(InvalidAssignment.selector);
        }

        $._maxPositionTotalAssetsDivisor = newMaxPositionTotalAssetsDivisor;

        emit UpdateMaxPositionTotalAssetsDivisor({
            newMaxPositionTotalAssetsDivisor: newMaxPositionTotalAssetsDivisor,
            oldMaxPositionTotalAssetsDivisor: oldMaxPositionTotalAssetsDivisor
        });
    }

    /**
     * @dev Implements {updateConduit} logic.
     * @param newConduit Address of the new conduit contract.
     */
    function _updateConduit(IConduit newConduit) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (address(newConduit) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldConduit = address($._conduit);

        if (address(newConduit) == oldConduit) {
            _revert(InvalidAssignment.selector);
        }

        $._conduit = newConduit;

        emit UpdateConduit({ newConduit: address(newConduit), oldConduit: oldConduit });
    }

    /**
     * @dev Implements {updateReservoir} logic.
     * @param newReservoir Address of the new reservoir contract.
     */
    function _updateReservoir(IReservoir newReservoir) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (address(newReservoir) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldReservoir = address($._reservoir);

        if (address(newReservoir) == oldReservoir) {
            _revert(InvalidAssignment.selector);
        }

        $._reservoir = newReservoir;

        emit UpdateReservoir({ newReservoir: address(newReservoir), oldReservoir: oldReservoir });
    }

    /**
     * @dev Implements {updateMaxExposureBps} logic.
     * @param market Address of the market contract.
     * @param newMaxExposureBps Value of the new maximum exposure bps.
     */
    function _updateMaxExposureBps(address market, uint256 newMaxExposureBps) internal {
        EntryPointStorage storage $ = _getEntryPointStorage();

        if (newMaxExposureBps < _BASIS_POINTS) {
            _revert(InsufficientMaxExposureBps.selector);
        }

        uint256 oldMaxExposureBps = $._maxExposureBps[market];

        $._maxExposureBps[market] = newMaxExposureBps;

        emit UpdateMaxExposureBps({
            market: market,
            newMaxExposureBps: newMaxExposureBps,
            oldMaxExposureBps: oldMaxExposureBps
        });
    }

    /**
     * @dev Implements {updateFeeBps} logic.
     * @param market Address of the market contract.
     * @param newFeeBps Values of the new fees.
     */
    function _updateFeeBps(address market, FeeBps memory newFeeBps) internal {
        EntryPointStorage storage $ = _getEntryPointStorage();

        uint256 newTotalFeeBps;

        unchecked {
            newTotalFeeBps = newFeeBps.conduitFeeBps + newFeeBps.reservoirFeeBps + newFeeBps.payoffFeeBps;
        }

        if (newTotalFeeBps > _MAX_TOTAL_FEE_BPS) {
            _revert(ExceededMaxTotalFeeBps.selector);
        }

        FeeBps memory oldFeeBps = $._feeBps[market];

        $._feeBps[market] = newFeeBps;

        emit UpdateFeeBps({ market: market, newFeeBps: newFeeBps, oldFeeBps: oldFeeBps });
    }

    /**
     * @dev Revokes market authority and deletes its exposure bps and fee configuration.
     * @param market Address of the market contract to remove.
     */
    function _removeMarket(address market) private {
        EntryPointStorage storage $ = _getEntryPointStorage();

        uint256 oldMaxExposureBps = $._maxExposureBps[market];
        FeeBps memory oldFeeBps = $._feeBps[market];

        uint256 oldTotalFeeBps;

        unchecked {
            oldTotalFeeBps = oldFeeBps.conduitFeeBps + oldFeeBps.reservoirFeeBps + oldFeeBps.payoffFeeBps;
        }

        if (oldMaxExposureBps == 0 && oldTotalFeeBps == 0) {
            _revert(RemovingUnconfiguredMarket.selector);
        }

        _revokeRole(_AUTHORITY_ROLE, market);

        delete $._maxExposureBps[market];
        delete $._feeBps[market];

        emit UpdateMaxExposureBps({ market: market, newMaxExposureBps: 0, oldMaxExposureBps: oldMaxExposureBps });

        emit UpdateFeeBps({
            market: market,
            newFeeBps: FeeBps({ conduitFeeBps: 0, reservoirFeeBps: 0, payoffFeeBps: 0 }),
            oldFeeBps: oldFeeBps
        });
    }

    /**
     * @dev Activity queue containing all queued markets and positions.
     * @return queue Storage reference to the activity queue.
     */
    function _activityQueue() private view returns (EnumerableQueue.Queue storage) {
        EntryPointStorage storage $ = _getEntryPointStorage();

        return $._activityQueue;
    }

    /**
     * @dev Checks if a queue item is active and not expired by utilizing a callback stored at the time of entry.
     * @param item Queue item to check.
     * @return active Whether the queue item is active.
     */
    function _isItemActive(EnumerableQueue.Item memory item) private view returns (bool) {
        (bool success, bytes memory data) = item.market.staticcall(item.marketId);

        if (success && data.length >= 32) {
            return abi.decode(data, (bool));
        } else {
            return false;
        }
    }
}
