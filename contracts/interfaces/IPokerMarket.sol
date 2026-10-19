// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { IEntryPoint } from "./IEntryPoint.sol";
import { IDrandBeacon } from "./IDrandBeacon.sol";
import { IPlaymarketsEnterCallback } from "./IPlaymarketsEnterCallback.sol";

/**
 * @title IPokerMarket
 * @author Poker Team.
 * @notice Shared interface for the poker outcome markets. One contract per game variant — `OmahaMarket` and
 * `HoldemMarket` — each behind its own proxy and each implementing this interface in full, so integrations differ
 * only by the address they point at.
 * @dev Extends `IDrandBeacon`, which carries the events, errors and constants of the drand half of the randomness.
 */
interface IPokerMarket is IDrandBeacon, IPlaymarketsEnterCallback {
    /// @notice Possible outcomes of a poker round.
    enum GameOutcome {
        PLAYER1,
        PLAYER2,
        PLAYER3,
        PUSH
    }

    /// @notice Represents a user's bet for a specific game.
    struct UserBet {
        address user;
        uint256 gameIndex;
        mapping(GameOutcome => uint256) userShares;
    }

    /// @notice Stores metadata and state information for a poker game.
    /// @dev Append-only: this struct is the value type of a mapping held behind a UUPS proxy, so new fields may be
    /// added at the end but existing ones must never be reordered, removed or retyped.
    /// @param isFinalized Whether the game has been settled by `finalizeGame`.
    /// @param encryptedSalt Commitment to the server seed, `keccak256(serverSeed)`, published on the first buy.
    /// @param unencryptedSalt Server seed itself, written only once `finalizeGame` reveals it.
    /// @param totalShares Total outcome shares outstanding across the game.
    /// @param roundStartTime Timestamp the current round began at.
    /// @param roundIndex Index of the current round, incremented by every `finalizeRound`.
    /// @param randomnessRound Beacon round the current betting round's cards are dealt from, fixed by `pause`.
    /// @param randomness Every verified beacon round of this game, chained together by `finalizeRound`.
    struct GameData {
        bool isFinalized;
        bytes32 encryptedSalt;
        bytes unencryptedSalt;
        uint256 totalShares;
        uint256 roundStartTime;
        uint256 roundIndex;
        /// @custom:oz-renamed-from randomnessBlock
        uint256 randomnessRound;
        /// @custom:oz-renamed-from randomnessBlockHash
        bytes32 randomness;
    }

    /* ========================== EVENTS ========================== */

    /** @notice Emitted when a user buys shares for a specific outcome in a game.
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

    /** @notice Emitted when a user sells all shares for a specific outcome in a game.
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

    /** @notice Emitted when a betting round is finalized and prices are updated.
     * @param gameIndex Index of the current game.
     * @param roundIndex Index of the finalized round.
     * @param randomnessRound Beacon round this round's cards were dealt from.
     * @param randomness Value of that beacon round.
     */
    event FinalizeRound(
        uint256 indexed gameIndex,
        uint256 indexed roundIndex,
        uint256 randomnessRound,
        bytes32 randomness
    );

    /** @notice Emitted when a poker game is finalized and the winning outcome is set.
     * @param gameOutcome Winning outcome.
     * @param finalizedGame Index of the finalized game.
     * @param currentGame Index of the newly started game.
     */
    event FinalizeGame(GameOutcome gameOutcome, uint256 finalizedGame, uint256 currentGame);

    /**
     * @notice Emitted when the owner force-finalizes a game without an outcome.
     * @param finalizedGame Index of the force-finalized game.
     * @param currentGame Index of the newly started game.
     */
    event ForceFinalizeGame(uint256 finalizedGame, uint256 currentGame);

    /** @notice Emitted when the server seed is revealed, carrying every input to the final randomness.
     * @dev Everything needed to re-derive and check `finalRandomness` off chain is in this one log.
     * @param gameIndex Index of the finalized game.
     * @param serverSeed Revealed server seed, the preimage of the committed `encryptedSalt`.
     * @param randomness Every verified beacon round of the game, chained together.
     * @param finalRandomness `keccak256(abi.encode(serverSeed, randomness))`.
     */
    event RevealServerSeed(uint256 indexed gameIndex, bytes serverSeed, bytes32 randomness, bytes32 finalRandomness);

    /** @notice Emitted when the asset address is updated.
     * @param newAsset Address of the new asset.
     * @param oldAsset Address of the previous asset.
     */
    event UpdateAsset(address newAsset, address oldAsset);

    /** @notice Emitted when the authorized signer address is updated.
     * @param newSigner Address of the new signer.
     * @param oldSigner Address of the previous signer.
     */
    event UpdateSigner(address newSigner, address oldSigner);

    /** @notice Emitted when the entry point address is updated.
     * @param newEntryPoint Address of the new entry point.
     * @param oldEntryPoint Address of the previous entry point.
     */
    event UpdateEntryPoint(address newEntryPoint, address oldEntryPoint);

    /* ========================== ERRORS ========================== */

    /// @dev Thrown when a zero address is provided where it is not allowed.
    error InvalidAddress();

    /// @dev Thrown when an invalid or zero amount is provided.
    error InvalidAmount();

    /// @dev Thrown when an action requires a finalized game but the game is not finalized.
    error GameNotFinalized();

    /// @dev Thrown when a required string parameter is empty.
    error InvalidString();

    /// @dev Thrown when an invalid assignment or state transition is attempted.
    error InvalidAssignment();

    /// @dev Thrown when an invalid bytes value is provided.
    error InvalidBytes();

    /// @dev Thrown when signature recovery does not match the authorized signer.
    error IncorrectSignatureRecovery();

    /// @dev Thrown when the provided game index is invalid or not initialized.
    error InvalidGameIndex();

    /// @dev Thrown when the provided salt does not match the committed encrypted salt.
    error InvalidSalt();

    /// @dev Thrown when a buy action is attempted after the round cutoff time.
    error RoundCutoffExceeded();

    /// @dev Thrown whenn the input randomness bytes does not match the expected combined random bytes.
    error InvalidRandomness();

    /// @dev Thrown when the game is already finalized.
    error GameAlreadyFinalized();

    /// @dev Thrown when buying an outcome whose buy price is zero, i.e. one that can no longer win.
    error OutcomeNotTradable();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Returns the player1 price at game start.
     */
    function PLAYER1_PRICE() external view returns (uint256);

    /**
     * @notice Returns the player2 price at game start.
     */
    function PLAYER2_PRICE() external view returns (uint256);

    /**
     * @notice Returns the player3 price at game start.
     */
    function PLAYER3_PRICE() external view returns (uint256);

    /**
     * @notice Returns the push price at game start.
     */
    function PUSH_PRICE() external view returns (uint256);

    /**
     * @notice Returns the winning game outcome price at game end.
     */
    function WIN_PRICE() external view returns (uint256);

    /**
     * @notice Returns the losing game outcome price at game end.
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
     * @notice Returns the asset address.
     */
    function asset() external view returns (IERC20);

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
    ) external view returns (bool, bytes32, bytes memory, uint256, uint256, uint256, uint256, bytes32);

    /**
     * @notice Finalizes a betting round.
     * @param player1BuyPrice Buy price to set for player1.
     * @param player2BuyPrice Buy price to set for player2.
     * @param player3BuyPrice Buy price to set for player3.
     * @param pushBuyPrice Buy price to set for push.
     * @param player1SellPrice Sell price to set for player1.
     * @param player2SellPrice Sell price to set for player2.
     * @param player3SellPrice Sell price to set for player3.
     * @param pushSellPrice Sell price to set for push.
     * @param beaconSignature Signature of the round's beacon round, a 64 byte G1 point.
     * @param signature Signer-provided signature to authorize finalizeRound.
     */
    function finalizeRound(
        uint256 player1BuyPrice,
        uint256 player2BuyPrice,
        uint256 player3BuyPrice,
        uint256 pushBuyPrice,
        uint256 player1SellPrice,
        uint256 player2SellPrice,
        uint256 player3SellPrice,
        uint256 pushSellPrice,
        bytes memory beaconSignature,
        bytes memory signature
    ) external;

    /**
     * @notice Finalizes a game of poker, revealing the server seed and mixing in the game's beacon rounds.
     *
     * @param gameOutcome The game outcome that won that game.
     * @param serverSeed The server seed, preimage of the `encryptedSalt` committed on the first buy of the game.
     * @param finalRandomness Must equal `keccak256(abi.encode(serverSeed, randomness))`, the river's round included.
     * @param beaconSignature Signature of the round the river is dealt from, a 64 byte G1 point.
     * @param signature Signer-provided signature to authorize finalizeGame.
     */
    function finalizeGame(
        GameOutcome gameOutcome,
        bytes memory serverSeed,
        bytes32 finalRandomness,
        bytes memory beaconSignature,
        bytes memory signature
    ) external;

    /**
     * @notice Voids the current game once its pinned beacon round is `BEACON_TIMEOUT` overdue. Callable by anyone.
     * @dev Positions are then sold back at the last posted sell prices.
     */
    function voidGame() external;

    /**
     * @notice Ends the current game without an outcome and starts the next one. Callable by the owner.
     */
    function forceFinalizeGame() external;

    /**
     * @notice Bets an amount.
     * @param gameOutcome The game outcome to bet on.
     * @param amount The amount of tokens to bet.
     * @param encryptedSalt Commitment to the server seed, `keccak256(serverSeed)`. Consumed only on the first buy
     * of a game, which is what opens the game; ignored on every later buy though still part of the signed payload.
     * Because it travels inside the signer-authorized quote, the value committed is always the server's, never the
     * submitting user's.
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
     * @notice Updates the entry point address.
     * @param newEntryPoint Address of the new entry point.
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external;

    /**
     * @notice Updates the asset address.
     * @param newAsset Address of the new asset.
     */
    function updateAsset(IERC20 newAsset) external;

    /**
     * @notice Updates the signer address.
     * @param newSigner Address of the new signer.
     */
    function updateSigner(address newSigner) external;

    /**
     * @notice Pauses buying and selling, and fixes the beacon round the next `finalizeRound` deals from.
     * @dev Also the required prelude to finalization: `finalizeRound` and `finalizeGame` are `whenPaused` and unpause
     * on their way out. The pause is market-wide, which is why each game variant is its own deployment.
     */
    function pause() external;

    /**
     * @notice Unpauses buying and selling.
     */
    function unpause() external;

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
