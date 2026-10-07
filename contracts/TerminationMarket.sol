// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import { Math } from "@openzeppelin/contracts/utils/math/Math.sol";

import { AccessControlUpgradeable } from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { PausableUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import { ReentrancyGuardUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import { EIP712Upgradeable } from "@openzeppelin/contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";

import { UD60x18, ud, uUNIT, UNIT } from "@prb/math/src/UD60x18.sol";

import { IEntryPoint } from "./interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "./interfaces/IPlaymarketsEnterCallback.sol";
import { ITerminationMarket, IMarket } from "./interfaces/ITerminationMarket.sol";
import { _OPERATOR_ROLE, _OWNER_ROLE, _DEFAULT_ITERATIONS } from "./shared/Constants.sol";
import { IncorrectSignatureRecovery, InvalidAddress, InvalidAssignment } from "./shared/Errors.sol";
import { UpdateEntryPoint, UpdateDefaultAsset } from "./shared/Events.sol";
import { _revert } from "./shared/Globals.sol";
import { PositionState } from "./shared/Types.sol";
import { DrandBeacon } from "./utils/DrandBeacon.sol";

/**
 * @title TerminationMarket
 * @author Playmarkets Team
 * @notice Manages termination market sessions and position lifecycle.
 * @dev Implements a time-based settlement curve with three phases: linear, accelerated linear, and exponential growth.
 * Positions are opened against a market session and closed based on elapsed time since the market start.
 */
contract TerminationMarket is
    ITerminationMarket,
    DrandBeacon,
    EIP712Upgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;
    using ECDSA for bytes32;

    /* ========================== STATE VARIABLES ========================== */

    // keccak256("OpenPosition(uint256 marketIndex,bytes32 encryptedSalt)")
    /// @dev Open position typehash.
    bytes32 private constant _OPEN_POSITION_TYPEHASH =
        0x4981c508484c0a81a457167851478bdccf7c3b114d30fd9d9630ec18c0bb6304;

    // keccak256("ClosePosition(uint256 closePositionTimeMs,uint256 marketIndex,address user)")
    /// @dev Close position typehash.
    bytes32 private constant _CLOSE_POSITION_TYPEHASH =
        0xcd5188513af25b0cddff00bc651e56dae686c21aa0f6e1084b60ffcb1c3a9a6c;

    /// @dev Maximum termination market duration in milliseconds.
    uint256 private constant _MAX_MARKET_DURATION_MS = 92_000;

    /// @dev Range to which the derived number is constrained.
    uint256 private constant _DERIVED_NUMBER_RANGE = 9890;

    /// @dev Minimum value for the derived number.
    uint256 private constant _MIN_DERIVED_NUMBER = 110;

    /// @dev Maximum value for the derived number.
    uint256 private constant _MAX_DERIVED_NUMBER = _MIN_DERIVED_NUMBER + _DERIVED_NUMBER_RANGE - 1;

    /// @dev Time past a market's end after which the owner can void it, if it was never finalized.
    uint256 private constant _VOID_DELAY = 10 minutes;

    /// @dev Window, in seconds from initialization, in which positions can be opened.
    uint256 private constant _OPEN_POSITION_WINDOW = 7;

    /// @dev Threshold for phase 1 to phase 2 transition in milliseconds.
    uint256 private constant _LINEAR_GROWTH_THRESHOLD_MS = 10_000;

    /// @dev Threshold for linear to exponential transition in milliseconds.
    uint256 private constant _EXPONENTIAL_GROWTH_THRESHOLD_MS = 20_000;

    /// @dev Precision divisor for calculating settlement for phase 1 and 2.
    uint256 private constant _SETTLEMENT_PRECISION = 1e4;

    /// @dev Growth rate multiplier for phase 2.
    uint256 private constant _LINEAR_GROWTH_MULTIPLIER = 2;

    /// @dev Exponent for exponential growth formula: t^P (1.5 in fixed-point).
    UD60x18 private constant _CONSTANT_P = UD60x18.wrap(1.5e18);

    /// @dev Scaling coefficient for exponential growth: K * t^P (0.039 in fixed-point).
    UD60x18 private constant _CONSTANT_K = UD60x18.wrap(0.039e18);

    /// @dev Base coefficient for exponential phase, i.e. 4.0x starting multiplier (4.0 in fixed-point).
    UD60x18 private constant _COEFFICIENT_FOUR = UD60x18.wrap(4e18);

    /// @dev Reciprocal of {_CONSTANT_P}, inverting the exponential phase back into a time (0.66... fixed-point).
    UD60x18 private constant _INVERSE_CONSTANT_P = UD60x18.wrap(666666666666666667);

    /* ========================== ERC7201 STORAGE ========================== */

    /// @custom:storage-location erc7201:raindecision.storage.TerminationMarket
    struct TerminationMarketStorage {
        uint256 _startingMarketIndex;
        uint256 _currentMarketIndex;
        address _signer;
        IERC20 _defaultAsset;
        IEntryPoint _entryPoint;
        /// @custom:oz-renamed-from _randomNumberService
        address __deprecated_randomNumberService;
        mapping(uint256 marketIndex => Market market) _markets;
        /// @custom:oz-renamed-from _requestMarketMap
        mapping(uint256 => uint256) __deprecated_requestMarketMap;
        mapping(bytes32 positionId => PositionData positionData) _positions;
    }

    // keccak256(abi.encode(uint256(keccak256("raindecision.storage.TerminationMarket")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant TerminationMarketStorageLocation =
        0x786166be5d9cd656c4b703bb7e4a283989c13130abad3e830711881a0da06200;

    function _getTerminationMarketStorage() private pure returns (TerminationMarketStorage storage $) {
        assembly {
            $.slot := TerminationMarketStorageLocation
        }
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function startingMarketIndexTermination() public view returns (uint256) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return $._startingMarketIndex;
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function currentMarketIndexTermination() public view returns (uint256) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return $._currentMarketIndex;
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function signer() public view returns (address) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return $._signer;
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function defaultAsset() public view returns (address) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return address($._defaultAsset);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function entryPoint() public view returns (address) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return address($._entryPoint);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function marketTermination(uint256 marketIndex) public view returns (Market memory) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return $._markets[marketIndex];
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function positionData(bytes32 positionId) public view returns (PositionData memory) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        return $._positions[positionId];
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
     * @param signer_ Address of the signer wallet.
     * @param defaultAsset_ Address of the default asset token.
     * @param entryPoint_ Address of the entry point contract.
     */
    function initialize(
        address initialOwner_,
        address signer_,
        IERC20 defaultAsset_,
        IEntryPoint entryPoint_
    ) external initializer {
        __EIP712_init("TerminationMarket", "1");
        __ReentrancyGuard_init();
        __Pausable_init();
        __AccessControl_init();
        __UUPSUpgradeable_init();

        if (initialOwner_ == address(0)) {
            _revert(InvalidAddress.selector);
        }

        _setRoleAdmin(_OPERATOR_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);

        _grantRole(_OPERATOR_ROLE, address(entryPoint_));
        _grantRole(_OWNER_ROLE, initialOwner_);

        _updateSigner(signer_);
        _updateDefaultAsset(defaultAsset_);
        _updateEntryPoint(entryPoint_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc ITerminationMarket
     */
    function openPositionTermination(
        uint256 amount,
        bytes memory previousSalt,
        bytes memory previousSignature,
        bytes32 encryptedSalt,
        bytes memory signature
    ) external whenNotPaused nonReentrant {
        uint256 marketIndex = currentMarketIndexTermination();
        Market memory market = marketTermination(marketIndex);

        if (market.marketState == MarketState.UNINITIALIZED) {
            _validateInitializeMarket(marketIndex, encryptedSalt, signature);
            _initializeNextMarket(marketIndex, encryptedSalt);
        } else if (block.timestamp > market.initializeTime + _OPEN_POSITION_WINDOW) {
            // Past the window an open can only start a fresh market, which first settles the current one.
            _finalizeMarket(marketIndex, market, previousSalt, previousSignature);

            marketIndex = _advanceMarketIndex(marketIndex);

            _validateInitializeMarket(marketIndex, encryptedSalt, signature);
            _initializeNextMarket(marketIndex, encryptedSalt);
        }

        bytes32 positionId = generatePositionId(msg.sender, marketIndex);
        PositionData memory position = positionData(positionId);

        if (position.amount > 0 && !position.closed) {
            _revert(PositionNotClosed.selector);
        }

        IERC20 asset = IERC20(defaultAsset());
        bytes memory activityCallback = abi.encodeWithSelector(this.isMarketActive.selector, marketIndex);
        (uint256 processedAmount, , uint256 processedOriginalAmount) = IEntryPoint(entryPoint()).enter(
            asset,
            msg.sender,
            amount,
            _DEFAULT_ITERATIONS,
            activityCallback
        );

        _openPosition(positionId, msg.sender, processedAmount, marketIndex);

        emit OpenPositionTermination({
            marketIndexTermination: marketIndex,
            positionId: positionId,
            user: msg.sender,
            amount: processedAmount,
            originalAmount: processedOriginalAmount
        });
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function closePositionTermination(uint256 closePositionTimeMs, bytes memory signature) external nonReentrant {
        uint256 marketIndex = currentMarketIndexTermination();
        Market memory market = marketTermination(marketIndex);
        uint256 timeElapsedMs = _validateClosePosition(market, closePositionTimeMs, signature, msg.sender);
        bytes32 positionId = generatePositionId(msg.sender, marketIndex);
        PositionData memory position = positionData(positionId);

        if (position.amount == 0) {
            _revert(PositionNonexistent.selector);
        }

        if (position.closed) {
            _revert(PositionAlreadyClosed.selector);
        }

        uint256 settlement = _closePosition(positionId, position, timeElapsedMs);

        emit ClosePositionTermination({
            marketIndexTermination: marketIndex,
            positionId: positionId,
            user: position.user,
            settlement: settlement,
            closePositionTimeMs: closePositionTimeMs,
            timeElapsedMs: timeElapsedMs
        });
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function forceInitializeMarketTermination(
        bytes memory previousSalt,
        bytes memory previousSignature,
        bytes32 encryptedSalt
    ) external onlyRole(_OWNER_ROLE) {
        uint256 marketIndex = currentMarketIndexTermination();
        Market memory market = marketTermination(marketIndex);

        if (market.marketState != MarketState.UNINITIALIZED) {
            _finalizeMarket(marketIndex, market, previousSalt, previousSignature);

            marketIndex = _advanceMarketIndex(marketIndex);
        }

        _initializeNextMarket(marketIndex, encryptedSalt);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function voidMarketTermination() external onlyRole(_OWNER_ROLE) {
        uint256 marketIndex = currentMarketIndexTermination();
        Market memory market = marketTermination(marketIndex);

        if (market.marketState != MarketState.INITIALIZED) {
            _revert(MarketNotInitialized.selector);
        }

        if (block.timestamp <= _marketEndTime(market.randomnessRound) + _VOID_DELAY) {
            _revert(MarketInProgress.selector);
        }

        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        $._markets[marketIndex].marketState = MarketState.VOIDED;

        _releaseMarket(marketIndex);
        _advanceMarketIndex(marketIndex);

        emit VoidMarketTermination({ marketIndexTermination: marketIndex });
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function refundPositionTermination(uint256 marketIndex) external nonReentrant {
        if (marketTermination(marketIndex).marketState != MarketState.VOIDED) {
            _revert(MarketNotVoided.selector);
        }

        bytes32 positionId = generatePositionId(msg.sender, marketIndex);
        PositionData memory position = positionData(positionId);

        if (position.amount == 0) {
            _revert(PositionNonexistent.selector);
        }

        if (position.closed) {
            _revert(PositionAlreadyClosed.selector);
        }

        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        $._positions[positionId].closed = true;
        $._entryPoint.settle($._defaultAsset, position.user, PositionState.PROFIT, position.amount);

        emit RefundPositionTermination({
            marketIndexTermination: marketIndex,
            positionId: positionId,
            user: position.user,
            amount: position.amount
        });
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function finalizeLegacyMarketTermination(uint256 marketIndex, bytes memory salt) external onlyRole(_OWNER_ROLE) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();
        Market memory market = $._markets[marketIndex];

        if (market.marketState != MarketState.STARTED) {
            _revert(MarketNotInitialized.selector);
        }

        if (market.encryptedSalt != keccak256(abi.encode(salt))) {
            _revert(PreviousMarketValidationFailed.selector);
        }

        // Derived the way the VRF version did, from the oracle number stored in the `randomness` slot.
        uint256 hashedSeed = uint256(keccak256(abi.encode(market.randomness, salt)));
        uint256 derivedNumber = (hashedSeed % _DERIVED_NUMBER_RANGE) + _MIN_DERIVED_NUMBER;

        $._markets[marketIndex].marketState = MarketState.FINALIZED;
        $._markets[marketIndex].derivedNumber = derivedNumber;
        $._markets[marketIndex].salt = salt;

        _releaseMarket(marketIndex);

        emit FinalizeMarketTermination({
            marketIndexTermination: marketIndex,
            derivedNumber: derivedNumber,
            salt: salt,
            randomness: bytes32(market.randomness)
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
     * @inheritdoc ITerminationMarket
     */
    function updateSigner(address newSigner) external onlyRole(_OWNER_ROLE) {
        _updateSigner(newSigner);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function updateDefaultAsset(IERC20 newDefaultAsset) external onlyRole(_OWNER_ROLE) {
        _updateDefaultAsset(newDefaultAsset);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(_OWNER_ROLE) {
        _updateEntryPoint(newEntryPoint);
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
     * @inheritdoc ITerminationMarket
     */
    function isMarketActive(uint256 marketIndex) external view returns (bool) {
        Market memory market = marketTermination(marketIndex);

        if (market.marketState != MarketState.INITIALIZED) {
            return false;
        }

        return block.timestamp <= _marketEndTime(market.randomnessRound);
    }

    /**
     * @inheritdoc ITerminationMarket
     */
    function generatePositionId(address user, uint256 index) public pure returns (bytes32) {
        return keccak256(abi.encode(user, index));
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
     * @dev Implements {updateSigner} logic.
     * @param newSigner Address of the new signer wallet.
     */
    function _updateSigner(address newSigner) private {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        if (newSigner == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldSigner = $._signer;

        if (newSigner == oldSigner) {
            _revert(InvalidAssignment.selector);
        }

        $._signer = newSigner;

        emit UpdateSigner({ newSigner: newSigner, oldSigner: oldSigner });
    }

    /**
     * @dev Implements {updateDefaultAsset} logic.
     * @param newDefaultAsset Address of the new default asset token.
     */
    function _updateDefaultAsset(IERC20 newDefaultAsset) private {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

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
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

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
     * @dev Moves the current market index on to the next market. Only ever called once the market it leaves
     * behind has been finalized, which is what establishes that its round is over.
     * @param marketIndex Index of the current market.
     * @return nextMarketIndex Index of the market that is now current.
     */
    function _advanceMarketIndex(uint256 marketIndex) private returns (uint256) {
        unchecked {
            marketIndex += 1;
        }

        _getTerminationMarketStorage()._currentMarketIndex = marketIndex;

        return marketIndex;
    }

    /**
     * @dev Initializes a new market. Stores market metadata and targets the randomness round.
     * @param marketIndex Index of the market to be initialized.
     * @param encryptedSalt Encrypted salt to allow market verification.
     */
    function _initializeNextMarket(uint256 marketIndex, bytes32 encryptedSalt) private {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        if ($._markets[marketIndex].marketState != MarketState.UNINITIALIZED) {
            _revert(MarketAlreadyInitialized.selector);
        }

        // The round is the first the beacon publishes after the position window closes, so its value cannot
        // exist while positions are still being opened, and cannot be ground against the committed salt.
        uint256 randomnessRound = _roundAfter(block.timestamp + _OPEN_POSITION_WINDOW);

        $._markets[marketIndex].marketState = MarketState.INITIALIZED;
        $._markets[marketIndex].index = marketIndex;
        $._markets[marketIndex].initializeTime = block.timestamp;
        $._markets[marketIndex].randomnessRound = randomnessRound;
        $._markets[marketIndex].encryptedSalt = encryptedSalt;

        emit TargetRandomnessRound({
            gameIndex: marketIndex,
            randomnessRound: randomnessRound,
            publishTime: _roundTime(randomnessRound)
        });

        emit InitializeMarketTermination({
            marketIndexTermination: marketIndex,
            initializeTime: block.timestamp,
            encryptedSalt: encryptedSalt,
            randomnessRound: randomnessRound
        });
    }

    /**
     * @dev Opens a position for the current termination market.
     * @param positionId Unique position identifier.
     * @param user Address of the user opening the position.
     * @param amount Position amount.
     * @param marketIndex Current market index.
     */
    function _openPosition(bytes32 positionId, address user, uint256 amount, uint256 marketIndex) private {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        if ($._markets[marketIndex].marketState != MarketState.INITIALIZED) {
            _revert(MarketNotInitialized.selector);
        }

        unchecked {
            $._markets[marketIndex].totalAssets += amount;
        }

        $._positions[positionId].user = user;
        $._positions[positionId].amount = amount;
    }

    /**
     * @dev Closes a termination position and calculates settlement.
     * @param positionId Unique position identifier.
     * @param position Position data.
     * @param timeElapsedMs Time elapsed since market start.
     * @return settlement Settlement from closing the position.
     */
    function _closePosition(
        bytes32 positionId,
        PositionData memory position,
        uint256 timeElapsedMs
    ) private returns (uint256) {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        uint256 settlement = _calculateSettlement(position.amount, timeElapsedMs);

        $._positions[positionId].closed = true;

        IERC20 asset = $._defaultAsset;

        $._entryPoint.settle(asset, position.user, PositionState.PROFIT, settlement);

        return settlement;
    }

    /**
     * @dev Finalizes a market, revealing the salt it committed to and the beacon round it was dealt from.
     *
     * This is the first call able to compute the market's crash, so it is also the one that establishes the
     * round is over: it reverts until the crash has passed.
     * Nobody can bring that moment forward by claiming an early crash, because the salt has to hash to the
     * commitment made before the beacon round existed.
     *
     * @param marketIndex Index of the market to finalize.
     * @param market Market to finalize.
     * @param salt Salt the market committed to.
     * @param signature Signature of the market's beacon round, a 64 byte G1 point.
     */
    function _finalizeMarket(
        uint256 marketIndex,
        Market memory market,
        bytes memory salt,
        bytes memory signature
    ) private {
        uint256 curveStartTime = _roundTime(market.randomnessRound);

        // Cheap rejection while no crash is even possible yet, before paying to verify a beacon round.
        if (block.timestamp <= curveStartTime + _settlementDelay(_crashMultiplier(_MAX_DERIVED_NUMBER))) {
            _revert(MarketInProgress.selector);
        }

        if (market.encryptedSalt != keccak256(abi.encode(salt))) {
            _revert(PreviousMarketValidationFailed.selector);
        }

        bytes32 randomness = _verifyRandomness(market.randomnessRound, signature);
        uint256 hashedSeed = uint256(_combineRandomness(salt, randomness));
        uint256 derivedNumber = (hashedSeed % _DERIVED_NUMBER_RANGE) + _MIN_DERIVED_NUMBER;

        if (block.timestamp <= curveStartTime + _settlementDelay(_crashMultiplier(derivedNumber))) {
            _revert(MarketInProgress.selector);
        }

        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        $._markets[marketIndex].marketState = MarketState.FINALIZED;
        $._markets[marketIndex].derivedNumber = derivedNumber;
        $._markets[marketIndex].randomness = uint256(randomness);
        $._markets[marketIndex].salt = salt;

        _releaseMarket(marketIndex);

        emit FinalizeMarketTermination({
            marketIndexTermination: marketIndex,
            derivedNumber: derivedNumber,
            salt: salt,
            randomness: randomness
        });
    }

    /**
     * @dev Restores the market's principal to the reservoir and removes it from the activity queue.
     * @param marketIndex Index of the market to release.
     */
    function _releaseMarket(uint256 marketIndex) private {
        TerminationMarketStorage storage $ = _getTerminationMarketStorage();

        IEntryPoint cachedEntryPoint = $._entryPoint;
        bytes memory activityCallback = abi.encodeWithSelector(this.isMarketActive.selector, marketIndex);

        cachedEntryPoint.restore($._defaultAsset, activityCallback);
        cachedEntryPoint.dequeue(activityCallback);
    }

    /**
     * @dev Validates market initialization conditions.
     * @param marketIndex Index of the market to be initialized.
     * @param encryptedSalt Encrypted salt to allow market verification.
     * @param signature Signature to authorize the market initialization.
     */
    function _validateInitializeMarket(
        uint256 marketIndex,
        bytes32 encryptedSalt,
        bytes memory signature
    ) private view {
        bytes32 structHash = keccak256(abi.encode(_OPEN_POSITION_TYPEHASH, marketIndex, encryptedSalt));

        _validateSignature(structHash, signature);
    }

    /**
     * @dev Validates close position conditions.
     * @param market Market pertaining to the position.
     * @param closePositionTimeMs Timestamp, in milliseconds, when the position was closed.
     * @param signature Signature to authorize the position closing.
     * @param user Address of the user closing the position.
     * @return timeElapsedMs Validated time elapsed.
     */
    function _validateClosePosition(
        Market memory market,
        uint256 closePositionTimeMs,
        bytes memory signature,
        address user
    ) private view returns (uint256) {
        if (market.marketState != MarketState.INITIALIZED) {
            _revert(MarketNotInitialized.selector);
        }

        uint256 timeElapsedMs;

        unchecked {
            timeElapsedMs = closePositionTimeMs - (_roundTime(market.randomnessRound) * 1000);
        }

        if (timeElapsedMs > _MAX_MARKET_DURATION_MS) {
            _revert(ExceededMaxMarketDuration.selector);
        }

        bytes32 structHash = keccak256(abi.encode(_CLOSE_POSITION_TYPEHASH, closePositionTimeMs, market.index, user));

        _validateSignature(structHash, signature);

        return timeElapsedMs;
    }

    /**
     * @dev Crash multiplier, in hundredths, that a derived number stands for: 110 is 90.91x, 9999 is 1.01x.
     * Rounded up, so the crash is never placed earlier than the backend shows it.
     * @param derivedNumber Number derived for the market.
     */
    function _crashMultiplier(uint256 derivedNumber) internal pure returns (uint256) {
        return Math.ceilDiv(1e6, derivedNumber);
    }

    /**
     * @dev Seconds from the start of the settlement curve until a market with `derivedNumber` can be closed
     * out at `crashMultiplier`, capped at the maximum market duration.
     *
     * Inverts {_calculateSettlement} at the multiplier the derived number stands for. Rounded up to the
     * second, so the answer is never earlier than the crash it is derived from.
     *
     * @param crashMultiplier Crash multiplier, in hundredths, see {_crashMultiplier}.
     */
    function _settlementDelay(uint256 crashMultiplier) internal pure returns (uint256) {
        uint256 crashTimeMs;

        unchecked {
            if (crashMultiplier <= (2 * _SETTLEMENT_PRECISION) / 100) {
                // Inverse of phase 1, where the multiplier is the elapsed time plus the base precision.
                crashTimeMs = (crashMultiplier * 100) - _SETTLEMENT_PRECISION;
            } else if (crashMultiplier <= (4 * _SETTLEMENT_PRECISION) / 100) {
                // Inverse of phase 2, where the multiplier is twice the elapsed time.
                crashTimeMs = (crashMultiplier * 100) / _LINEAR_GROWTH_MULTIPLIER;
            } else {
                // Inverse of phase 3: t = ((m / 4 - 1) / K) ^ (1 / P), in seconds over the threshold.
                UD60x18 multiplier = ud(crashMultiplier * 1e16);
                UD60x18 growthFactor = (multiplier / _COEFFICIENT_FOUR) - UNIT;
                UD60x18 timeOverThresholdSeconds = (growthFactor / _CONSTANT_K).pow(_INVERSE_CONSTANT_P);

                crashTimeMs = _EXPONENTIAL_GROWTH_THRESHOLD_MS + (timeOverThresholdSeconds.unwrap() / 1e15);
            }

            uint256 maxDelay = _MAX_MARKET_DURATION_MS / 1000;
            uint256 delay = (crashTimeMs + 999) / 1000;

            return delay > maxDelay ? maxDelay : delay;
        }
    }

    /**
     * @dev Timestamp a market's settlement curve runs out at, after which its positions can no longer close.
     * @param randomnessRound Beacon round the market's settlement curve begins at.
     */
    function _marketEndTime(uint256 randomnessRound) private pure returns (uint256) {
        return _roundTime(randomnessRound) + _MAX_MARKET_DURATION_MS / 1000;
    }

    /**
     * @dev Validates an EIP-712 signature against the authorized signer.
     * @param structHash Keccak256 hash of the EIP-712 typed structured data.
     * @param signature Signature to verify.
     */
    function _validateSignature(bytes32 structHash, bytes memory signature) private view {
        bytes32 digest = _hashTypedDataV4(structHash);

        if (signer() != digest.recover(signature)) {
            _revert(IncorrectSignatureRecovery.selector);
        }
    }

    /**
     * @dev Calculates settlement based on elapsed time.
     *
     * NOTE: Calculations for each phase are as follows:
     * - phase 1 (0-10s)    : Linear growth from 1.0x to 2.0x (adds 0.0001x per ms).
     * - phase 2 (10-20s)   : Accelerated linear growth from 2.0x to 4.0x (adds 0.0002x per ms).
     * - phase 3 (20s+)     : Exponential growth starting at 4.0x using formula: 4 * (1 + K * t^P).
     *
     * @param amount Position amount.
     * @param timeElapsedMs Time elapsed since the position window closed in milliseconds.
     * @return settlement Calculated settlement.
     */
    function _calculateSettlement(uint256 amount, uint256 timeElapsedMs) private pure returns (uint256) {
        uint256 settlement;

        unchecked {
            if (timeElapsedMs <= _LINEAR_GROWTH_THRESHOLD_MS) {
                // Calculating phase 1 multiplier by adding base precision to elapsed time.
                uint256 multiplier = timeElapsedMs + _SETTLEMENT_PRECISION;

                settlement = (amount * multiplier) / _SETTLEMENT_PRECISION;
            } else if (timeElapsedMs <= _EXPONENTIAL_GROWTH_THRESHOLD_MS) {
                // Calculating phase 2 multiplier by doubling elapsed time.
                uint256 multiplier = timeElapsedMs * _LINEAR_GROWTH_MULTIPLIER;

                settlement = (amount * multiplier) / _SETTLEMENT_PRECISION;
            } else {
                // Calculating time over threshold with fixed-point precision in seconds.
                UD60x18 timeOverThresholdSeconds = ud(
                    ((timeElapsedMs - _EXPONENTIAL_GROWTH_THRESHOLD_MS) * uUNIT) / 1000
                );

                // Applying exponential curve.
                UD60x18 timeExponent = timeOverThresholdSeconds.pow(_CONSTANT_P);

                // Calculating growth factor: 1 + K * t^P.
                UD60x18 growthFactor = UNIT + _CONSTANT_K * timeExponent;

                // Finally, calculating phase 3 multiplier by applying the 4x coefficient.
                uint256 multiplier = (_COEFFICIENT_FOUR * growthFactor).unwrap();

                settlement = (amount * multiplier) / uUNIT;
            }
        }

        return settlement;
    }
}
