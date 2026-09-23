// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

import { IERC5267 } from "@openzeppelin/contracts/interfaces/IERC5267.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IMarket } from "./IMarket.sol";
import { IRandomNumberService } from "./IRandomNumberService.sol";

/**
 * @title IBlackjackMarket
 * @author Playmarkets Team
 * @notice Interface for the blackjack market contract.
 */
interface IBlackjackMarket is IMarket, IERC5267 {
    /// @dev Possible outcomes of a blackjack game.
    enum GameOutcome {
        PLAYER,
        DEALER,
        PUSH
    }

    /// @dev Represents a user's bet for a specific game.
    struct UserBet {
        address user;
        uint256 gameIndex;
        mapping(GameOutcome => uint256) userShares;
    }

    /// @dev Stores metadata and state information for a blackjack game.
    struct GameData {
        bool isFinalized;
        bytes32 encryptedSalt;
        bytes unencryptedSalt;
        uint256 vrfRandomNumber;
        uint256 totalShares;
        uint256 roundStartTime;
        uint256 roundIndex;
    }

    /* ========================== EVENTS ========================== */

    /**
     * @notice Emitted when a user buys shares for a specific outcome in a game.
     * @param user Address of the buyer.
     * @param gameIndex Index of the game.
     * @param gameOutcome Outcome the user bought shares for.
     * @param amountBeforeFees Amount input by user.
     * @param amountAfterFees Processed Amount after fees.
     * @param fees Platform fee.
     * @param shares Number of shares.
     */
    event Buy(
        address indexed user,
        uint256 indexed gameIndex,
        GameOutcome gameOutcome,
        uint256 amountBeforeFees,
        uint256 amountAfterFees,
        uint256 fees,
        uint256 shares
    );

    /**
     * @notice Emitted when a user sells all shares for a specific outcome in a game.
     * @param user Address of the seller.
     * @param gameIndex Index of the game.
     * @param gameOutcome Outcome the user sold shares for.
     * @param amount Amount returned to the user.
     * @param shares Number of shares.
     */
    event Sell(
        address indexed user,
        uint256 indexed gameIndex,
        GameOutcome gameOutcome,
        uint256 amount,
        uint256 shares
    );

    /**
     * @notice Emitted when a betting round is finalized and prices are updated.
     * @param gameIndex Index of the current game.
     * @param roundIndex Index of the finalized round.
     */
    event FinalizeRound(uint256 indexed gameIndex, uint256 indexed roundIndex);

    /**
     * @notice Emitted when a blackjack game is finalized and the winning outcome is set.
     * @param gameOutcome Winning outcome.
     * @param finalizedGame Index of the finalized game.
     * @param currentGame Index of the newly started game.
     */
    event FinalizeGame(GameOutcome gameOutcome, uint256 finalizedGame, uint256 currentGame);

    /**
     * @notice Emitted when randomness is received and the blackjack game starts.
     * @param gameIndex Index of the game.
     * @param randomNumber Random number provided by the RNG.
     * @param requestId RNG request identifier.
     */
    event StartBlackjack(uint256 gameIndex, uint256 randomNumber, uint256 requestId, uint256 blackjackStartTime);

    /**
     * @notice Emitted when the asset address is updated.
     * @param newAsset Address of the new asset.
     * @param oldAsset Address of the previous asset.
     */
    event UpdateAsset(address newAsset, address oldAsset);

    /**
     * @notice Emitted when the rng address is updated.
     * @param newRng Address of the new rng.
     * @param oldRng Address of the previous rng.
     */
    event UpdateRandomNumberService(address newRng, address oldRng);

    /**
     * @notice Emitted when the authorized signer address is updated.
     * @param newSigner Address of the new signer.
     * @param oldSigner Address of the previous signer.
     */
    event UpdateSigner(address newSigner, address oldSigner);

    /**
     * @notice Emitted when the entry point address is updated.
     * @param newEntryPoint Address of the new entry point.
     * @param oldEntryPoint Address of the previous entry point.
     */
    event UpdateEntryPoint(address newEntryPoint, address oldEntryPoint);

    /* ========================== ERRORS ========================== */

    /**
     * @dev Thrown when the game is already finalized.
     */
    error GameAlreadyFinalized();

    /**
     * @dev Thrown when an action requires a finalized game but the game is not finalized.
     */
    error GameNotFinalized();

    /**
     * @dev Thrown when an invalid bytes value is provided.
     */
    error InvalidBytes();

    /**
     * @dev Thrown when the provided game index is invalid or not initialized.
     */
    error InvalidGameIndex();

    /**
     * @dev Thrown whenn the input randomness bytes does not match the expected combined random bytes.
     */
    error InvalidRandomness();

    /**
     * @dev Thrown when the provided salt does not match the committed encrypted salt.
     */
    error InvalidSalt();

    /**
     * @dev Thrown when a required string parameter is empty.
     */
    error InvalidString();

    /**
     * @dev Thrown when VRF randomness has not been set for the game.
     */
    error InvalidVrfRandomNumber();

    /**
     * @dev Thrown when a buy action is attempted after the round cutoff time.
     */
    error RoundCutoffExceeded();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Returns the player price at game start.
     */
    function PLAYER_PRICE() external view returns (uint256);

    /**
     * @notice Returns the dealer price at game start.
     */
    function DEALER_PRICE() external view returns (uint256);

    /**
     * @notice Returns the push price at game start.
     */
    function PUSH_PRICE() external view returns (uint256);

    /**
     * @notice Returns the winning game outcome price at game end.
     */
    function WIN_PRICE() external view returns (uint256);

    /**
     * @notice Returns the losiing game outcome price at game end.
     */
    function LOSE_PRICE() external view returns (uint256);

    /**
     * @notice Returns the current share buying price for a specific outcome in a given game.
     * @param gameIndex The index of the game.
     * @param gameOutcome The outcome whose share price is queried.
     */
    function buyPrices(uint256 gameIndex, GameOutcome gameOutcome) external view returns (uint256);

    /**
     * @notice Returns the current share selling price for a specific outcome in a given game.
     * @param gameIndex The index of the game.
     * @param gameOutcome The outcome whose share price is queried.
     */
    function sellPrices(uint256 gameIndex, GameOutcome gameOutcome) external view returns (uint256);

    /**
     * @notice Address of the default asset token.
     */
    function defaultAsset() external view returns (IERC20);

    /**
     * @notice Returns the rng address.
     */
    function rng() external view returns (IRandomNumberService);

    /**
     * @notice Returns the address of authorized signer.
     */
    function signer() external view returns (address);

    /**
     * @notice Returns the index of current game.
     */
    function gameIndex() external view returns (uint256);

    /**
     * @notice Returns the game data for a certain game.
     * @param gameIndex The game index to to return game data of.
     */
    function gameData(
        uint256 gameIndex
    ) external view returns (bool, bytes32, bytes memory, uint256, uint256, uint256, uint256);

    /**
     * @notice Finalizes a betting round.
     * @param playerBuyPrice Buy price to set for player.
     * @param dealerBuyPrice Buy price to set for dealer.
     * @param pushBuyPrice Buy price to set for push.
     * @param playerSellPrice Sell price to set for player.
     * @param dealerSellPrice Sell price to set for dealer.
     * @param pushSellPrice Sell price to set for push.
     * @param signature Signer-provided signature to authorize finalizeRound.
     */
    function finalizeRound(
        uint256 playerBuyPrice,
        uint256 dealerBuyPrice,
        uint256 pushBuyPrice,
        uint256 playerSellPrice,
        uint256 dealerSellPrice,
        uint256 pushSellPrice,
        bytes memory signature
    ) external;

    /**
     * @notice Finalizes a game of blackjack.
     * @param gameOutcome The game outcome that won that game.
     * @param unencryptedSalt Unencrypted salt generated and stored in encrypted form in the first round.
     * @param finalRandomness The combined random bytes derived from the VRF random number and unencrypted salt.
     * @param signature Signer-provided signature to authorize finalizeGame.
     */
    function finalizeGame(
        GameOutcome gameOutcome,
        bytes memory unencryptedSalt,
        bytes32 finalRandomness,
        bytes memory signature
    ) external;

    /**
     * @notice Bets an amount.
     * @param gameOutcome The game outcome to bet on.
     * @param amount The amount of tokens to bet.
     * @param encryptedSalt The encrypted hash to be stored in the first round.
     * @param signature Signer-provided signature to authorize buy.
     * @param deadline Time after which buy transaction is invalid.
     */
    function buy(
        GameOutcome gameOutcome,
        uint256 amount,
        bytes32 encryptedSalt,
        bytes memory signature,
        uint256 deadline
    ) external;

    /**
     * @notice Allows a user to sell all their shares for a specific outcome in a given game.
     * @param gameOutcome The game outcome to sell shares of.
     * @param index Game Index to sell shares in.
     * @param deadline Time after which sell transaction is invalid.
     * @param signature Signer-provided signature to authorize sell.
     */
    function sell(GameOutcome gameOutcome, uint256 index, uint256 deadline, bytes memory signature) external;

    /**
     * @notice Callback function used by the RNG service to provide randomness.
     * @param requestId Oracle request identifier.
     * @param randomNumber Randomness value.
     */
    function fulfillRandomnessBlackjack(uint256 requestId, uint256 randomNumber) external;

    /**
     * @notice Updates the entry point address.
     * @param newEntryPoint Address of the new entry point.
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external;

    /**
     * @notice Updates the default asset address.
     * @param newAsset Address of the new asset.
     */
    function updateDefaultAsset(IERC20 newAsset) external;

    /**
     * @notice Updates the random number service address.
     * @param newRng Address of the new random number service.
     */
    function updateRandomNumberService(IRandomNumberService newRng) external;

    /**
     * @notice Updates the signer address.
     * @param newSigner Address of the new signer.
     */
    function updateSigner(address newSigner) external;

    /**
     * @notice Returns whether a game is active or not.
     * @param gameIndex_ Index of game to check.
     */
    function isActive(uint256 gameIndex_) external view returns (bool);

    /**
     * @notice Converts user's asset amount to shares.
     * @param gameOutcome The game outcome whose price is used for conversion.
     * @param amount The amount of assets to convert into shares.
     */
    function userAmountToShares(GameOutcome gameOutcome, uint256 amount) external view returns (uint256);

    /**
     * @notice Converts user's shares to asset amount.
     * @param gameOutcome The game outcome whose price is used for conversion.
     * @param shares The amount of shares to convert into asset amount.
     * @param index The game index thats prices are used.
     */
    function userSharesToAmount(GameOutcome gameOutcome, uint256 shares, uint256 index) external view returns (uint256);

    /**
     * @notice Returns the number of shares a user holds for a specific outcome and game.
     * @param user The user whose shares are returned.
     * @param gameIndex_ The game index in which user placed the bet.
     * @param gameOutcome The game outcome the user bet on.
     */
    function getUserShares(address user, uint256 gameIndex_, GameOutcome gameOutcome) external view returns (uint256);
}
