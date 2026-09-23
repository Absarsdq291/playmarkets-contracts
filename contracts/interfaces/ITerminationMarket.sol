// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC5267 } from "@openzeppelin/contracts/interfaces/IERC5267.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IMarket } from "./IMarket.sol";
import { IRandomNumberService } from "./IRandomNumberService.sol";

/**
 * @title ITerminationMarket
 * @author Playmarkets Team
 * @notice Interface for the termination market contract.
 */
interface ITerminationMarket is IMarket, IERC5267 {
    /* ========================== TYPES ========================== */

    /// @dev Represents the ongoing state of a termination market.
    enum MarketState {
        UNINITIALIZED,
        INITIALIZED,
        STARTED,
        FINALIZED
    }

    /// @dev Represents a single termination market session.
    struct Market {
        /// @custom:member marketState Represents the ongoing state of a termination market.
        MarketState marketState;
        /// @custom:member index Market index.
        uint256 index;
        /// @custom:member startTime Timestamp when the market started.
        uint256 startTime;
        /// @custom:member totalAssets Total assets committed to the market.
        uint256 totalAssets;
        /// @custom:member requestId Oracle request identifier.
        uint256 requestId;
        /// @custom:member randomNumber Random number received from the oracle.
        uint256 randomNumber;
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
     * @param requestId Oracle request identifier.
     */
    event FinalizeMarketTermination(
        uint256 marketIndexTermination,
        uint256 derivedNumber,
        bytes salt,
        uint256 requestId
    );

    /**
     * @dev Emitted when a request to start a termination market is made.
     * @param marketIndexTermination Index of the termination market.
     * @param requestId Oracle request identifier.
     */
    event InitializeMarketTermination(uint256 marketIndexTermination, uint256 requestId);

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
     * @dev Emitted when a termination market starts.
     * @param marketIndexTermination Index of the termination market.
     * @param startTime Epoch time when market started.
     * @param randomNumber Random number received from the oracle.
     * @param encryptedSalt Encrypted salt to allow market verification.
     * @param requestId Oracle request identifier.
     */
    event StartMarketTermination(
        uint256 marketIndexTermination,
        uint256 startTime,
        uint256 randomNumber,
        bytes32 encryptedSalt,
        uint256 requestId
    );

    /**
     * @dev Emitted when a termination position is closed.
     * @param marketIndexTermination Index of the termination market.
     * @param positionId Unique position identifier.
     * @param user Address of the user closing the position.
     * @param settlement Settlement from closing the position.
     * @param closePositionTimeMs Time at which user closed their position in milliseconds.
     * @param timeElapsedMs Time elapsed from market start until the position is closed in milliseconds.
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
     * @dev Thrown when a market action is attempted before the market is initialized.
     */
    error MarketNotInitialized();

    /**
     * @dev Thrown when a market action is attempted before the market is started.
     */
    error MarketNotStarted();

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
     * @param encryptedSalt Encrypted salt to allow market verification.
     * @param signature Signature to authorize the market initialization, if applicable.
     */
    function openPositionTermination(
        uint256 amount,
        bytes memory previousSalt,
        bytes32 encryptedSalt,
        bytes memory signature
    ) external;

    /**
     * @notice Fulfills a termination market using the provided randomness.
     *
     * Requirements:
     *
     * - the caller must be an authority.
     *
     * @param requestId Oracle request identifier.
     * @param randomNumber Random number received from the oracle.
     */
    function fulfillRandomness(uint256 requestId, uint256 randomNumber) external;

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
     *
     * @param previousSalt Salt used for random number generation in the previous termination market.
     * @param encryptedSalt Encrypted salt to allow market verification.
     */
    function forceInitializeMarketTermination(bytes memory previousSalt, bytes32 encryptedSalt) external;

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
     * @notice Queries whether a termination market is still active.
     *
     * NOTE: A termination market is considered active when its:
     * - state is `INITIALIZED`.
     * - time elapsed is less than the maximum termination market duration after the market has started.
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
     * @notice Address of the random number service contract.
     */
    function randomNumberService() external view returns (address);

    /**
     * @notice Termination market data associated with `marketIndex`.
     * @param marketIndex Index of the termination market.
     */
    function marketTermination(uint256 marketIndex) external view returns (Market memory);

    /**
     * @notice Termination market index associated with `requestId`.
     * @param requestId Oracle request identifier.
     * @return marketIndex Associated market index.
     */
    function requestMarketTerminationMap(uint256 requestId) external view returns (uint256);

    /**
     * @notice Position data associated with `positionId`.
     * @param positionId Unique identifier of the position.
     */
    function positionData(bytes32 positionId) external view returns (PositionData memory);
}
