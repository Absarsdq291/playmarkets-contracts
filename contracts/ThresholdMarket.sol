// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import { AccessControlUpgradeable } from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { PausableUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import { ReentrancyGuardUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";

import { IEntryPoint } from "./interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "./interfaces/IPlaymarketsEnterCallback.sol";
import { IRandomNumberService } from "./interfaces/IRandomNumberService.sol";
import { IThresholdMarket, IMarket } from "./interfaces/IThresholdMarket.sol";
import { _AUTHORITY_ROLE, _OPERATOR_ROLE, _OWNER_ROLE, _DEFAULT_ITERATIONS } from "./shared/Constants.sol";
import { InvalidAddress, InvalidAmount, InvalidAssignment } from "./shared/Errors.sol";
import { UpdateEntryPoint, UpdateDefaultAsset, UpdateRandomNumberService } from "./shared/Events.sol";
import { _revert } from "./shared/Globals.sol";
import { PositionState } from "./shared/Types.sol";

/**
 * @title ThresholdMarket
 * @author Playmarkets Team
 * @notice Manages threshold position lifecycle and settlement.
 * @dev Positions are opened with a user-selected line and resolved by an oracle-provided random number. Settlement is
 * calculated based on the comparison between the selected line and the normalized random line. Position entry, exit,
 * fee processing, and exposure tracking are delegated to the entry point.
 */
contract ThresholdMarket is
    IThresholdMarket,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;

    /* ========================== STATE VARIABLES ========================== */

    /// @dev Blocks to confirm before sending the oracle request callback.
    uint16 private constant _CALLBACK_CONFIRMATIONS = 3;

    /// @dev Duration for which a position remains valid.
    uint256 private constant _POSITION_VALIDITY_DURATION = 86_400;

    /// @dev Factor by which random line must be normalized. Also serves as the line space upper bound used for profit
    /// settlement, where payout multiplier is `_RANDOM_LINE_NORMALIZATION_FACTOR / line`.
    uint256 private constant _RANDOM_LINE_NORMALIZATION_FACTOR = 100;

    /* ========================== ERC7201 STORAGE ========================== */

    /// @custom:storage-location erc7201:playmarkets.storage.ThresholdMarket
    struct ThresholdMarketStorage {
        uint256 _minLine;
        uint256 _maxLine;
        IERC20 _defaultAsset;
        IEntryPoint _entryPoint;
        IRandomNumberService _randomNumberService;
        mapping(bytes32 positionId => PositionData positionData) _positions;
        mapping(uint256 requestId => bytes32 positionId) _requestPositionMap;
    }

    // keccak256(abi.encode(uint256(keccak256("playmarkets.storage.ThresholdMarket")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant ThresholdMarketStorageLocation =
        0xd6cbe7c6a8fcd4565708f983373052dc31216c4cd1f060e7e3bbd8136aa61200;

    function _getThresholdMarketStorage() private pure returns (ThresholdMarketStorage storage $) {
        assembly {
            $.slot := ThresholdMarketStorageLocation
        }
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function minLine() public view returns (uint256) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return $._minLine;
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function maxLine() public view returns (uint256) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return $._maxLine;
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function defaultAsset() public view returns (address) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return address($._defaultAsset);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function entryPoint() public view returns (address) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return address($._entryPoint);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function randomNumberService() public view returns (address) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return address($._randomNumberService);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function positionData(bytes32 positionId) public view returns (PositionData memory) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return $._positions[positionId];
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function requestPositionMap(uint256 requestId) public view returns (bytes32) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        return $._requestPositionMap[requestId];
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
     * @param initialOwner_ Address that will initially become an owner.
     * @param minLine_ Value of the minimum line.
     * @param maxLine_ Value of the maximum line.
     * @param defaultAsset_ Address of the default asset token.
     * @param entryPoint_ Address of the entry point contract.
     * @param randomNumberService_ Address of the random number service contract.
     */
    function initialize(
        address initialOwner_,
        uint256 minLine_,
        uint256 maxLine_,
        IERC20 defaultAsset_,
        IEntryPoint entryPoint_,
        IRandomNumberService randomNumberService_
    ) external initializer {
        __ReentrancyGuard_init();
        __Pausable_init();
        __AccessControl_init();
        __UUPSUpgradeable_init();

        if (initialOwner_ == address(0)) {
            _revert(InvalidAddress.selector);
        }

        _setRoleAdmin(_AUTHORITY_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OPERATOR_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);

        _grantRole(_AUTHORITY_ROLE, address(randomNumberService_));
        _grantRole(_OPERATOR_ROLE, address(entryPoint_));
        _grantRole(_OWNER_ROLE, initialOwner_);

        _updateMinLine(minLine_);
        _updateMaxLine(maxLine_);
        _updateDefaultAsset(defaultAsset_);
        _updateEntryPoint(entryPoint_);
        _updateRandomNumberService(randomNumberService_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IThresholdMarket
     */
    function openPositionThreshold(uint256 amount, uint256 line) external whenNotPaused nonReentrant {
        if (line < minLine() || maxLine() < line) {
            _revert(LineOutOfRange.selector);
        }

        bytes32 positionId = generatePositionId(msg.sender);
        PositionData memory position = positionData(positionId);

        if (position.amount > 0 && !position.closed) {
            (bool wasExpired, uint256 replacementRequestId) = _handleExpiredPosition(positionId, position);

            if (wasExpired) {
                emit ReopenPositionThreshold({ replacementRequestId: replacementRequestId });

                return;
            } else {
                _revert(PositionNotClosed.selector);
            }
        }

        IERC20 asset = IERC20(defaultAsset());
        bytes memory activityCallback = abi.encodeWithSelector(this.isPositionActive.selector, positionId);
        (uint256 processedAmount, , uint256 processedOriginalAmount) = IEntryPoint(entryPoint()).enter(
            asset,
            msg.sender,
            amount,
            _DEFAULT_ITERATIONS,
            activityCallback
        );

        uint256 requestId = _openPosition(positionId, msg.sender, processedAmount, line);

        emit OpenPositionThreshold({
            positionId: positionId,
            user: msg.sender,
            amount: processedAmount,
            line: line,
            requestId: requestId,
            originalAmount: processedOriginalAmount
        });
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function fulfillRandomness(uint256 requestId, uint256 randomLine) external onlyRole(_AUTHORITY_ROLE) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        bytes32 positionId = $._requestPositionMap[requestId];
        PositionData memory position = $._positions[positionId];

        if (position.amount == 0) {
            _revert(PositionNonexistent.selector);
        }

        if (position.closed) {
            _revert(PositionAlreadyClosed.selector);
        }

        uint256 normalizedRandomLine = _normalizeRandomLine(randomLine);
        (uint256 settlement, PositionState positionState) = _closePosition(positionId, position, normalizedRandomLine);

        emit ClosePositionThreshold({
            positionId: positionId,
            user: position.user,
            settlement: settlement,
            positionState: positionState,
            normalizedRandomLine: normalizedRandomLine,
            requestId: requestId
        });
    }

    /**
     * @inheritdoc IMarket
     */
    function pause() external onlyRole(_OWNER_ROLE) {
        _pause();
    }

    /**
     * @inheritdoc IMarket
     */
    function unpause() external onlyRole(_OWNER_ROLE) {
        _unpause();
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function updateMinLine(uint256 newMinLine) external onlyRole(_OWNER_ROLE) {
        _updateMinLine(newMinLine);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function updateMaxLine(uint256 newMaxLine) external onlyRole(_OWNER_ROLE) {
        _updateMaxLine(newMaxLine);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function updateDefaultAsset(IERC20 newDefaultAsset) external onlyRole(_OWNER_ROLE) {
        _updateDefaultAsset(newDefaultAsset);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(_OWNER_ROLE) {
        _updateEntryPoint(newEntryPoint);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function updateRandomNumberService(IRandomNumberService newRandomNumberService) external onlyRole(_OWNER_ROLE) {
        _updateRandomNumberService(newRandomNumberService);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function playmarketsEnterCallback(
        IERC20 asset,
        address from,
        uint256 assets,
        uint256
    ) external onlyRole(_OPERATOR_ROLE) {
        asset.safeTransferFrom(from, msg.sender, assets * _DEFAULT_ITERATIONS);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function rainEnterCallback(
        IERC20 asset,
        address from,
        uint256 assets,
        uint256
    ) external onlyRole(_OPERATOR_ROLE) {
        asset.safeTransferFrom(from, msg.sender, assets * _DEFAULT_ITERATIONS);
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function isPositionActive(bytes32 positionId) external view returns (bool) {
        PositionData memory position = positionData(positionId);

        return position.amount > 0 && !position.closed;
    }

    /**
     * @inheritdoc IThresholdMarket
     */
    function generatePositionId(address user) public pure returns (bytes32) {
        return keccak256(abi.encode(user));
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
     * @dev Implements {updateMinLine} logic.
     * @param newMinLine Value of the new minimum line.
     */
    function _updateMinLine(uint256 newMinLine) private {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if (newMinLine == 0) {
            _revert(InvalidAmount.selector);
        }

        uint256 oldMinLine = $._minLine;

        if (newMinLine == oldMinLine) {
            _revert(InvalidAssignment.selector);
        }

        $._minLine = newMinLine;

        emit UpdateMinLine({ newMinLine: newMinLine, oldMinLine: oldMinLine });
    }

    /**
     * @dev Implements {updateMaxLine} logic.
     * @param newMaxLine Value of the new maximum line.
     */
    function _updateMaxLine(uint256 newMaxLine) private {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if (newMaxLine == 0) {
            _revert(InvalidAmount.selector);
        }

        uint256 oldMaxLine = $._maxLine;

        if (newMaxLine == oldMaxLine) {
            _revert(InvalidAssignment.selector);
        }

        $._maxLine = newMaxLine;

        emit UpdateMaxLine({ newMaxLine: newMaxLine, oldMaxLine: oldMaxLine });
    }

    /**
     * @dev Implements {updateDefaultAsset} logic.
     * @param newDefaultAsset Address of the new default asset token.
     */
    function _updateDefaultAsset(IERC20 newDefaultAsset) private {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if (address(newDefaultAsset) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldDefaultAsset = address($._defaultAsset);

        if (address(newDefaultAsset) == oldDefaultAsset) {
            _revert(InvalidAssignment.selector);
        }

        $._defaultAsset = newDefaultAsset;

        emit UpdateDefaultAsset({ newDefaultAsset: address(newDefaultAsset), oldDefaultAsset: oldDefaultAsset });
    }

    /**
     * @dev Implements {updateEntryPoint} logic.
     * @param newEntryPoint Address of the new entry point contract.
     */
    function _updateEntryPoint(IEntryPoint newEntryPoint) private {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if (address(newEntryPoint) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldEntryPoint = address($._entryPoint);

        if (address(newEntryPoint) == oldEntryPoint) {
            _revert(InvalidAssignment.selector);
        }

        $._entryPoint = newEntryPoint;

        emit UpdateEntryPoint({ newEntryPoint: address(newEntryPoint), oldEntryPoint: oldEntryPoint });
    }

    /**
     * @dev Implements {updateRandomNumberService} logic.
     * @param newRandomNumberService Address of the new random number service contract.
     */
    function _updateRandomNumberService(IRandomNumberService newRandomNumberService) private {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if (address(newRandomNumberService) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldRandomNumberService = address($._randomNumberService);

        if (address(newRandomNumberService) == oldRandomNumberService) {
            _revert(InvalidAssignment.selector);
        }

        $._randomNumberService = newRandomNumberService;

        emit UpdateRandomNumberService({
            newRandomNumberService: address(newRandomNumberService),
            oldRandomNumberService: oldRandomNumberService
        });
    }

    /**
     * @dev Opens a position and sends an oracle request.
     * @param positionId Unique position identifier.
     * @param user Address of the user opening the position.
     * @param amount Amount to open the position.
     * @param line Line selected for the position.
     * @return requestId Oracle request identifier.
     */
    function _openPosition(bytes32 positionId, address user, uint256 amount, uint256 line) private returns (uint256) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        if ($._positions[positionId].amount > 0) {
            uint256 previousRequestId = $._positions[positionId].requestId;

            delete $._positions[positionId];
            delete $._requestPositionMap[previousRequestId];
        }

        uint256 requestId = $._randomNumberService.requestVRF(
            user,
            IThresholdMarket.fulfillRandomness.selector,
            _CALLBACK_CONFIRMATIONS
        );

        unchecked {
            $._positions[positionId].expiryTime = block.timestamp + _POSITION_VALIDITY_DURATION;
        }

        $._positions[positionId].user = user;
        $._positions[positionId].amount = amount;
        $._positions[positionId].line = line;
        $._positions[positionId].requestId = requestId;

        $._requestPositionMap[requestId] = positionId;

        return requestId;
    }

    /**
     * @dev Closes a threshold position and triggers settlement, principal restoration, and queue dequeue through the
     * entry point in a single operation.
     *
     * NOTE: For {PositionState.PAYOFF}, the entry point disburses its accumulated payoff balance regardless of the
     * `settlement` value passed to {IEntryPoint-exit}.
     *
     * @param positionId Unique position identifier.
     * @param position Position data.
     * @param normalizedRandomLine Normalized random line.
     * @return settlement Settlement from closing the position.
     * @return positionState Resulting position outcome state.
     */
    function _closePosition(
        bytes32 positionId,
        PositionData memory position,
        uint256 normalizedRandomLine
    ) private returns (uint256, PositionState) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        (uint256 settlement, PositionState positionState) = _calculateSettlement(
            position.amount,
            position.line,
            normalizedRandomLine
        );

        $._positions[positionId].closed = true;

        IERC20 asset = $._defaultAsset;
        bytes memory activityCallback = abi.encodeWithSelector(this.isPositionActive.selector, positionId);

        $._entryPoint.exit(asset, position.user, positionState, settlement, activityCallback);

        return (settlement, positionState);
    }

    /**
     * @dev Handles expired position cleaning by issuing a replacement oracle request without re-entering the protocol.
     * The position's exposure remains committed in the entry point until the position is finally settled.
     *
     * @param positionId Unique position identifier.
     * @param position Position data.
     * @return wasExpired Whether the position was expired and handled.
     * @return replacementRequestId Replacement oracle request identifier.
     */
    function _handleExpiredPosition(bytes32 positionId, PositionData memory position) private returns (bool, uint256) {
        ThresholdMarketStorage storage $ = _getThresholdMarketStorage();

        bool wasExpired;
        uint256 replacementRequestId;

        if (block.timestamp > position.expiryTime) {
            replacementRequestId = $._randomNumberService.requestVRF(
                position.user,
                IThresholdMarket.fulfillRandomness.selector,
                _CALLBACK_CONFIRMATIONS
            );

            unchecked {
                $._positions[positionId].expiryTime = block.timestamp + _POSITION_VALIDITY_DURATION;
            }

            $._positions[positionId].requestId = replacementRequestId;

            $._requestPositionMap[replacementRequestId] = positionId;

            wasExpired = true;
        }

        return (wasExpired, replacementRequestId);
    }

    /**
     * @dev Calculates settlement and position state based on threshold outcome.
     *
     * NOTE: For {PositionState.PAYOFF}, the returned settlement is zero; the entry point disburses its accumulated
     * payoff balance directly during settlement. The current payoff is read here purely for event reporting.
     *
     * @param amount Position amount.
     * @param line Selected line.
     * @param randomLine Normalized random result.
     * @return settlement Calculated settlement.
     * @return positionState Resulting position outcome state.
     */
    function _calculateSettlement(
        uint256 amount,
        uint256 line,
        uint256 randomLine
    ) private view returns (uint256, PositionState) {
        uint256 settlement;
        PositionState positionState;

        if (randomLine <= line) {
            unchecked {
                settlement = (amount * _RANDOM_LINE_NORMALIZATION_FACTOR) / line;
            }

            positionState = PositionState.PROFIT;
        } else if (randomLine == _RANDOM_LINE_NORMALIZATION_FACTOR) {
            settlement = IEntryPoint(entryPoint()).payoff();

            positionState = PositionState.PAYOFF;
        } else {
            positionState = PositionState.LOSS;
        }

        return (settlement, positionState);
    }

    /**
     * @dev Normalizes random line for usage with position outcome.
     * @param randomLine Random line to normalize.
     * @return normalizedRandomLine Normalized random line.
     */
    function _normalizeRandomLine(uint256 randomLine) private pure returns (uint256) {
        unchecked {
            return (randomLine % _RANDOM_LINE_NORMALIZATION_FACTOR) + 1;
        }
    }
}
