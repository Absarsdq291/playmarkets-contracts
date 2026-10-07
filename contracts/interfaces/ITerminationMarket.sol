// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC5267 } from "@openzeppelin/contracts/interfaces/IERC5267.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IMarket } from "./IMarket.sol";
import { IDrandBeacon } from "./IDrandBeacon.sol";

/**
 * @title ITerminationMarket
 * @author Playmarkets Team
 * @notice Interface for the termination market contract.
 */
interface ITerminationMarket is IMarket, IERC5267, IDrandBeacon {
    /* ========================== TYPES ========================== */

    /// @dev Represents the ongoing state of a termination market.
    /// @custom:deprecated `STARTED` is only held by markets left over from the VRF version, settled with
    /// {finalizeLegacyMarketTermination}. A market runs its round while `INITIALIZED`.
    enum MarketState {
        UNINITIALIZED,
        INITIALIZED,
        STARTED,
        FINALIZED,
        VOIDED
    }

    /// @dev Represents a single termination market session.
    struct Market {
        /// @custom:member marketState Represents the ongoing state of a termination market.
        MarketState marketState;
        /// @custom:member index Market index.
        uint256 index;
        /// @custom:member initializeTime Timestamp when the market was initialized.
        /// @custom:oz-renamed-from startTime
        uint256 initializeTime;
        /// @custom:member totalAssets Total assets committed to the market.
        uint256 totalAssets;
        /// @custom:member randomnessRound Beacon round supplying the market's half of the randomness.
        /// @custom:oz-renamed-from requestId
        uint256 randomnessRound;
        /// @custom:member randomness Value of that beacon round, recorded once it is verified. Kept as uint256
        /// so the slot stays the type the VRF version stored its oracle number as.
        /// @custom:oz-renamed-from randomNumber
        uint256 randomness;
        /// @custom:member derivedNumber Number derived during market runtime.
        uint256 derivedNumber;
        /// @custom:member encryptedSalt Encrypted salt to allow market verification.
        bytes32 encryptedSalt;
        /// @custom:member salt Salt used during market runtime.
        bytes salt;
    }

    /// @dev Represents the full position definition at the time it is opened.
    struct PositionData {
        /// @custom:member user Address of the user who opened the position.
        address user;
        /// @custom:member amount Amount used to open the position.
        uint256 amount;
        /// @custom:member closed Whether the position has been closed.
        bool closed;
    }

    /* ========================== EVENTS ========================== */

    /**
     * @dev Emitted when a termination market is finalized.
     * @param marketIndexTermination Index of the termination market.
     * @param derivedNumber Number derived during market runtime.
     * @param salt Salt used during market runtime.
     * @param randomness Value of the beacon round the number was derived from.
     */
    event FinalizeMarketTermination(
        uint256 marketIndexTermination,
        uint256 derivedNumber,
        bytes salt,
        bytes32 randomness
    );

    /**
     * @dev Emitted when a termination market is initialized, opening its position window.
     * @param marketIndexTermination Index of the termination market.
     * @param initializeTime Epoch time when the market was initialized.
     * @param encryptedSalt Encrypted salt to allow market verification.
     * @param randomnessRound Beacon round supplying the market's half of the randomness.
     */
    event InitializeMarketTermination(
        uint256 marketIndexTermination,
        uint256 initializeTime,
        bytes32 encryptedSalt,
        uint256 randomnessRound
    );

    /**
     * @dev Emitted when a user opens a position in a termination market.
     * @param marketIndexTermination Index of the termination market.
     * @param positionId Unique position identifier.
     * @param user Address of the user opening the position.
     * @param amount Position amount.
     * @param originalAmount Original amount.
     */
    event OpenPositionTermination(
        uint256 marketIndexTermination,
        bytes32 positionId,
        address indexed user,
        uint256 amount,
        uint256 originalAmount
    );

    /**
     * @dev Emitted when a termination position is closed.
     * @param marketIndexTermination Index of the termination market.
     * @param positionId Unique position identifier.
     * @param user Address of the user closing the position.
     * @param settlement Settlement from closing the position.
     * @param closePositionTimeMs Time at which user closed their position in milliseconds.
     * @param timeElapsedMs Time elapsed from the settlement curve start until the position is closed in milliseconds.
     */
    event ClosePositionTermination(
        uint256 marketIndexTermination,
        bytes32 positionId,
        address indexed user,
        uint256 settlement,
        uint256 closePositionTimeMs,
        uint256 timeElapsedMs
    );

    /**
     * @dev Emitted when a termination market that was never finalized is voided, so its positions can be refunded.
     * @param marketIndexTermination Index of the termination market.
     */
    event VoidMarketTermination(uint256 marketIndexTermination);

    /**
     * @dev Emitted when a position in a voided termination market is refunded.
     * @param marketIndexTermination Index of the termination market.
     * @param positionId Unique position identifier.
     * @param user Address of the refunded user.
     * @param amount Amount refunded, the position amount.
     */
    event RefundPositionTermination(
        uint256 marketIndexTermination,
        bytes32 positionId,
        address indexed user,
        uint256 amount
    );

    /**
     * @dev Emitted when the address of the signer wallet is changed.
     * @param newSigner Address of the new signer wallet.
     * @param oldSigner Address of the previous signer wallet.
     */
    event UpdateSigner(address newSigner, address oldSigner);

    /* ========================== ERRORS ========================== */

    /**
     * @dev Thrown when market duration exceeds the allowed max.
     */
    error ExceededMaxMarketDuration();

    /**
     * @dev Thrown when total fee in basis points exceeds the maximum limit.
     */
    error ExceededMaxTotalFeeBps();

    /**
     * @dev Thrown when initializing a market that is already initialized.
     */
    error MarketAlreadyInitialized();

    /**
     * @dev Thrown when a new market is required while the current one is still running its round.
     */
    error MarketInProgress();

    /**
     * @dev Thrown when a market action is attempted before the market is initialized.
     */
    error MarketNotInitialized();

    /**
     * @dev Thrown when refunding a position in a market that was not voided.
     */
    error MarketNotVoided();

    /**
     * @dev Thrown when a position has already been closed.
     */
    error PositionAlreadyClosed();

    /**
     * @dev Thrown when the amount used to open a position is insufficient.
     */
    error PositionAmountInsufficient();

    /**
     * @dev Thrown when a referenced position does not exist.
     */
    error PositionNonexistent();

    /**
     * @dev Thrown when a position has not yet been closed.
     */
    error PositionNotClosed();

    /**
     * @dev Thrown when a previous market validation fails.
     */
    error PreviousMarketValidationFailed();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Opens a termination position in the current market round.
     * @param amount Position amount.
     * @param previousSalt Salt used for random number generation in the previous termination market.
     * @param previousSignature Signature of the previous market's beacon round, a 64 byte G1 point.
     * @param encryptedSalt Encrypted salt to allow market verification.
     * @param signature Signature to authorize the market initialization, if applicable.
     */
    function openPositionTermination(
        uint256 amount,
        bytes memory previousSalt,
        bytes memory previousSignature,
        bytes32 encryptedSalt,
        bytes memory signature
    ) external;

    /**
     * @notice Closes an active termination position.
     * @param closePositionTimeMs Timestamp, in milliseconds, at which the user attempts to close their position.
     * @param signature Signature to authorize the position closing.
     */
    function closePositionTermination(uint256 closePositionTimeMs, bytes memory signature) external;

    /**
     * @notice Forcefully initializes a new termination market and finalizes the previous if required.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - the current market must have crashed, and its salt and beacon round must be revealed.
     *
     * @param previousSalt Salt used for random number generation in the previous termination market.
     * @param previousSignature Signature of the previous market's beacon round, a 64 byte G1 point.
     * @param encryptedSalt Encrypted salt to allow market verification.
     */
    function forceInitializeMarketTermination(
        bytes memory previousSalt,
        bytes memory previousSignature,
        bytes32 encryptedSalt
    ) external;

    /**
     * @notice Voids the current termination market if it was never finalized, and moves on to the next one.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - the current market must be initialized and at least 10 minutes past its end.
     */
    function voidMarketTermination() external;

    /**
     * @notice Refunds the caller's position in a voided termination market at its position amount.
     * @param marketIndex Index of the voided termination market.
     */
    function refundPositionTermination(uint256 marketIndex) external;

    /**
     * @notice Settles a market left `STARTED` by the VRF version, deriving its number the way that version did.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - the market must be `STARTED` and `salt` must match its commitment.
     *
     * @param marketIndex Index of the legacy termination market.
     * @param salt Salt the market committed to.
     */
    function finalizeLegacyMarketTermination(uint256 marketIndex, bytes memory salt) external;

    /**
     * @notice Updates the address of the signer wallet.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newSigner` cannot be the zero address.
     * - `newSigner` cannot be equal to the existing signer wallet address.
     *
     * @param newSigner Address of the new signer wallet.
     */
    function updateSigner(address newSigner) external;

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
     * @notice Queries whether a termination market is still active.
     *
     * NOTE: A termination market is considered active from its initialization until the maximum termination
     * market duration has elapsed since its beacon round, where its settlement curve begins.
     *
     * @param marketIndex Index of the termination market to verify.
     * @return state Whether or not the market is active.
     */
    function isMarketActive(uint256 marketIndex) external view returns (bool);

    /**
     * @notice Generates a unique position identifier.
     * @param user Address of the user placing the position.
     * @param index Market index.
     * @return positionId Generated unique position identifier.
     */
    function generatePositionId(address user, uint256 index) external pure returns (bytes32);

    /**
     * @notice Index of the first termination market.
     */
    function startingMarketIndexTermination() external view returns (uint256);

    /**
     * @notice Index of the current termination market.
     */
    function currentMarketIndexTermination() external view returns (uint256);

    /**
     * @notice Address of the signer wallet.
     */
    function signer() external view returns (address);

    /**
     * @notice Address of the default asset token.
     */
    function defaultAsset() external view returns (address);

    /**
     * @notice Address of the entry point contract.
     */
    function entryPoint() external view returns (address);

    /**
     * @notice Termination market data associated with `marketIndex`.
     * @param marketIndex Index of the termination market.
     */
    function marketTermination(uint256 marketIndex) external view returns (Market memory);

    /**
     * @notice Position data associated with `positionId`.
     * @param positionId Unique identifier of the position.
     */
    function positionData(bytes32 positionId) external view returns (PositionData memory);
}
