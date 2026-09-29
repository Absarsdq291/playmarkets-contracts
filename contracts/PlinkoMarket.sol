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
import { IPlinkoMarket, IMarket } from "./interfaces/IPlinkoMarket.sol";
import { IRandomNumberService } from "./interfaces/IRandomNumberService.sol";
import { _AUTHORITY_ROLE, _OWNER_ROLE, _OPERATOR_ROLE } from "./shared/Constants.sol";
import { InvalidAddress, InvalidAmount, InvalidAssignment } from "./shared/Errors.sol";
import { UpdateEntryPoint, UpdateDefaultAsset, UpdateRandomNumberService } from "./shared/Events.sol";
import { _revert } from "./shared/Globals.sol";
import { PositionState } from "./shared/Types.sol";

/**
 * @title PlinkoMarket
 * @author Playmarkets Team
 * @notice Plinko game where a single VRF word is expanded into an independent, uniformly-distributed outcome for every
 * ball.
 */
contract PlinkoMarket is
    IPlinkoMarket,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;

    /// @dev Blocks to confirm before sending the VRF callback.
    uint16 private constant _CALLBACK_CONFIRMATIONS = 50;

    /// @dev Fixed-point scale for both the roll domain (CDF bucket limits) and the multiplier magnitude.
    uint256 private constant _BUCKET_SCALE = 1e18;

    /* ========================== STORAGE ========================== */

    /// @custom:storage-location erc7201:playmarkets.storage.PlinkoMarket
    struct PlinkoMarketStorage {
        IERC20 _defaultAsset;
        IEntryPoint _entryPoint;
        IRandomNumberService _randomNumberService;
        mapping(address player => PlinkoBet) plinkoPendingBets;
        mapping(uint256 requestId => address player) requestPlayer;
        mapping(uint256 risk => mapping(uint256 rows => Multiplier[])) multipliers;
    }

    // keccak256(abi.encode(uint256(keccak256("playmarkets.storage.PlinkoMarket")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant PlinkoMarketStorageLocation =
        0x5302fa5add074bd85d65f3de7b67e13faff28d52f78625cce3f9942433331c00;

    function _getPlinkoMarketStorage() private pure returns (PlinkoMarketStorage storage $) {
        assembly {
            $.slot := PlinkoMarketStorageLocation
        }
    }

    /* ========================== CONSTRUCTOR ========================== */

    /**
     * @dev Disables initializers for the implementation.
     * @custom:oz-upgrades-unsafe-allow constructor
     */
    constructor() {
        _disableInitializers();
    }

    /* ========================== INITIALIZER ========================== */

    /**
     * @notice Initializes contract, assigns roles, initializes state variables.
     * @param defaultAsset_ Address of the asset token.
     * @param rng_ Address of the random number service contract.
     * @param entryPoint_ Address of the entry point.
     */
    function initialize(IERC20 defaultAsset_, IRandomNumberService rng_, IEntryPoint entryPoint_) external initializer {
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        __AccessControl_init();
        __Pausable_init();

        if (address(defaultAsset_) == address(0) || address(rng_) == address(0) || address(entryPoint_) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_AUTHORITY_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OPERATOR_ROLE, _OWNER_ROLE);

        _grantRole(_OWNER_ROLE, msg.sender);

        _updateDefaultAsset(defaultAsset_);
        _updateRandomNumberService(rng_);
        _updateEntryPoint(entryPoint_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IPlinkoMarket
     */
    function defaultAsset() public view returns (address) {
        return address(_getPlinkoMarketStorage()._defaultAsset);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function entryPoint() public view returns (address) {
        return address(_getPlinkoMarketStorage()._entryPoint);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function randomNumberService() public view returns (address) {
        return address(_getPlinkoMarketStorage()._randomNumberService);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function plinkoPendingBets(
        address player
    )
        external
        view
        returns (bool resolved, uint256 amount, uint256 balls, uint256 risk, uint256 rows, uint256 requestId)
    {
        PlinkoBet memory bet = _getPlinkoMarketStorage().plinkoPendingBets[player];

        return (bet.resolved, bet.amount, bet.balls, bet.risk, bet.rows, bet.requestId);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function getMultipliers(uint256 risk, uint256 rows) external view returns (Multiplier[] memory) {
        return _getPlinkoMarketStorage().multipliers[risk][rows];
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function isActive(address player) public view returns (bool) {
        PlinkoBet storage bet = _getPlinkoMarketStorage().plinkoPendingBets[player];

        // `balls` is only ever non-zero for a placed bet, so players who never bet read as inactive.
        return bet.balls != 0 && !bet.resolved;
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function setAllMultipliers(
        uint256 risk,
        uint256[] calldata rowCounts,
        Multiplier[][] calldata multipliersList
    ) external onlyRole(_OWNER_ROLE) {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

        if (risk < 1 || risk > 3) {
            _revert(InvalidBetParameters.selector);
        }
        if (rowCounts.length != multipliersList.length) {
            _revert(LengthMismatch.selector);
        }

        for (uint256 i = 0; i < rowCounts.length; i++) {
            uint256 rows = rowCounts[i];
            Multiplier[] calldata table = multipliersList[i];
            uint256 tableLength = table.length;

            if (rows < 8 || rows > 16) {
                _revert(InvalidBetParameters.selector);
            }
            if (tableLength == 0) {
                _revert(InvalidMultiplierTable.selector);
            }

            // Replace, never append: a second call for the same (risk, rows) must not stack tables.
            delete $.multipliers[risk][rows];

            for (uint256 j = 0; j < tableLength; j++) {
                Multiplier calldata multiplier = table[j];

                // Enforce a contiguous, gapless CDF over the full roll domain.
                uint256 expectedLower = j == 0 ? 0 : table[j - 1].upperLimit + 1;
                if (multiplier.lowerLimit != expectedLower || multiplier.upperLimit < multiplier.lowerLimit) {
                    _revert(InvalidMultiplierTable.selector);
                }
                if (j == tableLength - 1 && multiplier.upperLimit != _BUCKET_SCALE - 1) {
                    _revert(InvalidMultiplierTable.selector);
                }

                $.multipliers[risk][rows].push(
                    Multiplier({
                        lowerLimit: multiplier.lowerLimit,
                        upperLimit: multiplier.upperLimit,
                        multiplier: multiplier.multiplier
                    })
                );
            }
        }
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function placePlinkoBet(uint256 amount, uint32 balls, uint8 risk, uint8 rows) external nonReentrant {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

        PlinkoBet memory existingBet = $.plinkoPendingBets[msg.sender];
        if (existingBet.amount != 0 && !existingBet.resolved) {
            _revert(UnresolvedBetStillActive.selector);
        }

        if (balls < 1 || balls > 100 || risk < 1 || risk > 3 || rows < 8 || rows > 16) {
            _revert(InvalidBetParameters.selector);
        }

        // A bet on an unseeded table would resolve every ball to a 0x multiplier — a guaranteed loss.
        if ($.multipliers[risk][rows].length == 0) {
            _revert(InvalidBetParameters.selector);
        }

        // Mark the bet active before entering so the entry point's liveness callback reports it live.
        $.plinkoPendingBets[msg.sender] = PlinkoBet({
            resolved: false,
            amount: 0,
            balls: balls,
            risk: risk,
            rows: rows,
            requestId: 0
        });

        // Commit funds through the entry point; fees and exposure are handled there. Each ball is one iteration.
        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, msg.sender);
        (uint256 processedAmount, , uint256 originalAmount) = $._entryPoint.enter(
            $._defaultAsset,
            msg.sender,
            amount,
            balls,
            marketId
        );
        uint256 fee = originalAmount - processedAmount;

        // A zero net stake would make the bet unresolvable ({fulfillPlinkoRandomness} treats
        // `amount == 0` as no active bet) and permanently lock the player out of the market.
        if (processedAmount == 0) {
            _revert(InvalidAmount.selector);
        }

        // Seed expansion: request ONE VRF word regardless of ball count. Each ball's roll is later derived
        // by hashing the seed with the ball index, giving independent uniform outcomes with no VRF-word
        // exhaustion and no per-ball request cost.
        uint256 requestId = $._randomNumberService.requestVRF(
            msg.sender,
            this.fulfillPlinkoRandomness.selector,
            _CALLBACK_CONFIRMATIONS
        );

        $.plinkoPendingBets[msg.sender].amount = processedAmount;
        $.plinkoPendingBets[msg.sender].requestId = requestId;
        $.requestPlayer[requestId] = msg.sender;

        emit PlinkoBetPlaced({
            player: msg.sender,
            amountBeforeFees: originalAmount,
            amountAfterFees: processedAmount,
            fees: fee,
            balls: balls,
            risk: risk,
            rows: rows,
            requestId: requestId
        });
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function fulfillPlinkoRandomness(uint256 requestId, uint256 randomNumber) external onlyRole(_AUTHORITY_ROLE) {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

        address player = $.requestPlayer[requestId];
        PlinkoBet memory bet = $.plinkoPendingBets[player];

        if (bet.amount == 0) {
            _revert(NoActiveBet.selector);
        }
        if (bet.resolved) {
            _revert(BetAlreadyResolved.selector);
        }

        // Bind the randomness to the exact game it was requested for: a stale or duplicate callback
        // from a previous request must not resolve the player's current bet.
        if (bet.requestId != requestId) {
            _revert(NoActiveBet.selector);
        }

        // The request is consumed; prevent it from ever resolving to a player again.
        delete $.requestPlayer[requestId];

        Multiplier[] memory multipliers = $.multipliers[bet.risk][bet.rows];
        uint256 multipliersLength = multipliers.length;
        uint256 balls = bet.balls;

        uint256 totalMultiplier;
        uint256[] memory inRangeMultipliers = new uint256[](balls);

        // One slot per bucket in the active table; index j is the same bucket the multiplier table
        // stores at j, so the landing distribution stays addressable off-chain.
        uint256[] memory bucketCounts = new uint256[](multipliersLength);

        for (uint256 i = 0; i < balls; ++i) {
            // Fresh, independent, uniform roll for this ball, derived from the single VRF word.
            uint256 roll = _rollForBall(randomNumber, i);

            for (uint256 j = 0; j < multipliersLength; ++j) {
                Multiplier memory multiplier = multipliers[j];

                if (multiplier.lowerLimit <= roll && roll <= multiplier.upperLimit) {
                    inRangeMultipliers[i] = multiplier.multiplier;
                    totalMultiplier += multiplier.multiplier;
                    ++bucketCounts[j];

                    break;
                }
            }
        }

        uint256 payout = (bet.amount * totalMultiplier) / _BUCKET_SCALE;

        $.plinkoPendingBets[player].resolved = true;

        IEntryPoint entryPoint_ = $._entryPoint;
        IERC20 asset = $._defaultAsset;
        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, player);

        // Settle the winnings to the player, if any.
        if (payout != 0) {
            entryPoint_.settle(asset, player, PositionState.PROFIT, payout);
        }

        // Release the locked exposure and return principal to the reservoir.
        entryPoint_.restore(asset, marketId);

        entryPoint_.dequeue(marketId);

        emit PlinkoBetResolved({
            player: player,
            amount: bet.amount,
            totalBetAmount: bet.amount * balls,
            balls: bet.balls,
            risk: bet.risk,
            rows: bet.rows,
            requestId: requestId,
            payout: payout,
            totalMultiplierByBallRatio: totalMultiplier / balls,
            inRangeMultipliers: inRangeMultipliers,
            bucketCounts: bucketCounts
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
     * @inheritdoc IPlinkoMarket
     */
    function updateDefaultAsset(IERC20 newDefaultAsset) external onlyRole(_OWNER_ROLE) {
        _updateDefaultAsset(newDefaultAsset);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(_OWNER_ROLE) {
        _updateEntryPoint(newEntryPoint);
    }

    /**
     * @inheritdoc IPlinkoMarket
     */
    function updateRandomNumberService(IRandomNumberService newRandomNumberService) external onlyRole(_OWNER_ROLE) {
        _updateRandomNumberService(newRandomNumberService);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function playmarketsEnterCallback(
        IERC20 asset_,
        address from,
        uint256 assets,
        uint256 iterations
    ) external onlyRole(_OPERATOR_ROLE) {
        asset_.safeTransferFrom(from, msg.sender, assets * iterations);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function rainEnterCallback(
        IERC20 asset_,
        address from,
        uint256 assets,
        uint256 iterations
    ) external onlyRole(_OPERATOR_ROLE) {
        asset_.safeTransferFrom(from, msg.sender, assets * iterations);
    }

    /**
     * @notice Derives a fresh, independent, uniformly-distributed roll for a single ball.
     * @dev Seed expansion: hashing the VRF seed with the ball index yields an unlimited number of
     * independent rolls from one VRF word. The result is taken modulo {_BUCKET_SCALE} so it lands in
     * the same CDF domain the multiplier limits are stored against.
     * @param vrfSeed The single VRF word backing the bet.
     * @param ballIndex Index of the ball being rolled.
     * @return The ball's roll in the range [0, _BUCKET_SCALE).
     */
    function _rollForBall(uint256 vrfSeed, uint256 ballIndex) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(vrfSeed, ballIndex))) % _BUCKET_SCALE;
    }

    /**
     * @dev Implements {updateDefaultAsset} logic.
     */
    function _updateDefaultAsset(IERC20 newDefaultAsset) private {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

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
     * @dev Migrates _OPERATOR_ROLE so the new entry point can invoke {playmarketsEnterCallback} and the old
     * one loses that privilege.
     */
    function _updateEntryPoint(IEntryPoint newEntryPoint) private {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

        if (address(newEntryPoint) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldEntryPoint = address($._entryPoint);

        if (address(newEntryPoint) == oldEntryPoint) {
            _revert(InvalidAssignment.selector);
        }

        $._entryPoint = newEntryPoint;

        if (oldEntryPoint != address(0)) {
            _revokeRole(_OPERATOR_ROLE, oldEntryPoint);
        }
        _grantRole(_OPERATOR_ROLE, address(newEntryPoint));

        emit UpdateEntryPoint({ newEntryPoint: address(newEntryPoint), oldEntryPoint: oldEntryPoint });
    }

    /**
     * @dev Implements {updateRandomNumberService} logic.
     * @dev Migrates _AUTHORITY_ROLE so the new RNG can invoke {fulfillPlinkoRandomness} and the old
     * one loses that privilege.
     */
    function _updateRandomNumberService(IRandomNumberService newRandomNumberService) private {
        PlinkoMarketStorage storage $ = _getPlinkoMarketStorage();

        if (address(newRandomNumberService) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldRandomNumberService = address($._randomNumberService);

        if (address(newRandomNumberService) == oldRandomNumberService) {
            _revert(InvalidAssignment.selector);
        }

        $._randomNumberService = newRandomNumberService;

        if (oldRandomNumberService != address(0)) {
            _revokeRole(_AUTHORITY_ROLE, oldRandomNumberService);
        }
        _grantRole(_AUTHORITY_ROLE, address(newRandomNumberService));

        emit UpdateRandomNumberService({
            newRandomNumberService: address(newRandomNumberService),
            oldRandomNumberService: oldRandomNumberService
        });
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
            revert InvalidAddress();
        }
    }
}
