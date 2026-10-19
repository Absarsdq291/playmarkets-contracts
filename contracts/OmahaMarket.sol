// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

import { AccessControlUpgradeable } from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { PausableUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import { ReentrancyGuardUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import { EIP712Upgradeable } from "@openzeppelin/contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";

import { IEntryPoint } from "./interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "./interfaces/IPlaymarketsEnterCallback.sol";
import { IPokerMarket } from "./interfaces/IPokerMarket.sol";
import { PositionState } from "./shared/Types.sol";
import { DrandBeacon } from "./utils/DrandBeacon.sol";

/**
 * @title OmahaMarket.
 * @author Poker Team.
 * @notice Outcome market for three-handed Omaha games, settling on the `PLAYER1`, `PLAYER2`, `PLAYER3` and `PUSH`
 * outcomes.
 */
contract OmahaMarket is
    IPokerMarket,
    DrandBeacon,
    AccessControlUpgradeable,
    EIP712Upgradeable,
    PausableUpgradeable,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;

    /* ========================== STATE VARIABLES ========================== */

    /// @notice Player1 price at game start.
    uint256 public constant PLAYER1_PRICE = 0.3246 ether;

    /// @notice Player2 price at game start.
    uint256 public constant PLAYER2_PRICE = 0.3246 ether;

    /// @notice Player3 price at game start.
    uint256 public constant PLAYER3_PRICE = 0.3246 ether;

    /// @notice Push price at game start.
    uint256 public constant PUSH_PRICE = 0.0262 ether;

    /// @notice Winner price at game end.
    uint256 public constant WIN_PRICE = 1 ether;

    /// @notice Loser price at game end.
    uint256 public constant LOSE_PRICE = 0;

    /// @dev EIP-712 domain name. Distinct per variant so a quote is legible about the market it was issued for.
    string internal constant EIP712_NAME = "OmahaMarket";

    /// @dev EIP-712 domain version.
    string internal constant EIP712_VERSION = "1";

    /// @dev Token decimals multiplier.
    uint256 internal constant DECIMALS_MULTIPLIER = 1e18;

    /// @dev Default number of iterations in a market.
    uint256 internal constant DEFAULT_ITERATIONS = 1;

    // keccak256("Buy(uint8 gameOutcome,bytes32 encryptedSalt,uint256 amount,uint256 gameIndex,uint256 deadline,uint256 roundIndex,address user)")
    /// @dev Buy typehash.
    bytes32 internal constant BUY_TYPEHASH = 0x308c04378c040496e7d82b97c6f6efe05d1af02ffaa270af27927c86ee9a784c;

    // keccak256("Sell(uint8 gameOutcome,uint256 index,uint256 deadline,uint256 roundIndex,address user)")
    /// @dev Sell typehash.
    bytes32 internal constant SELL_TYPEHASH = 0xc96518e9e10f5983726ade6b403c40db1e465f9bfefaa0d9c22abf35553bcac9;

    // keccak256("FinalizeRound(uint256 player1BuyPrice,uint256 player2BuyPrice,uint256 player3BuyPrice,uint256 pushBuyPrice,uint256 player1SellPrice,uint256 player2SellPrice,uint256 player3SellPrice,uint256 pushSellPrice,uint256 gameIndex,uint256 roundIndex,address user)")
    /// @dev Finalize Round typehash.
    bytes32 internal constant FINALIZE_ROUND_TYPEHASH =
        0x6c86845e769f10251cbec8d3548540254e3bde82a5baef0b911f90fe8c908551;

    // keccak256("FinalizeGame(uint8 gameOutcome,bytes32 finalRandomness,uint256 gameIndex,uint256 roundIndex,address user)")
    /// @dev Finalize Game typehash.
    bytes32 internal constant FINALIZE_GAME_TYPEHASH =
        0x408dee07d527edbc9b8a9d663caf4675e38e9ce72cabf7101437c351eb8ad80e;

    // keccak256("Owner")
    /// @dev Owner role, admin of every other role.
    bytes32 internal constant OWNER_ROLE = 0x929f3fd6848015f83b9210c89f7744e3941acae1195c8bf9f5798c090dc8f497;

    // keccak256("Caller")
    /// @dev Finalize functions caller role.
    bytes32 internal constant CALLER_ROLE = 0x19efed7511dad497f336fbaa05740ad432d42bb8e64228479f57ef6936bb2a9c;

    // keccak256("Operator")
    /// @dev Operator role.
    bytes32 internal constant OPERATOR_ROLE = 0x71b43d66088715f0148d07b45a38f510fffe2d5fd108ee7701691e554738d61b;

    /// @dev The storage variables below are append-only: this contract sits behind a UUPS proxy, so re-ordering or
    /// inserting between them would shift slots and corrupt existing state. Add new variables at the end only.

    /// @notice ERC20 asset used to open positions and for payouts.
    IERC20 public asset;

    /// @notice Mapping of game index => outcome => share buy price.
    /// @custom:oz-renamed-from prices
    mapping(uint256 => mapping(GameOutcome => uint256)) public buyPrices;

    /// @notice Mapping of user => game index => user bet data.
    mapping(address => mapping(uint256 => UserBet)) public userBets;

    /// @notice Mapping of game index to its associated game data.
    mapping(uint256 => GameData) public gameData;

    /// @notice Index of the ongoing game.
    uint256 public gameIndex;

    /// @notice Authorized signer address.
    address public signer;

    /// @notice Entry point contract.
    IEntryPoint public entryPoint;

    /// @notice Mapping of game index => outcome => share sell price.
    mapping(uint256 => mapping(GameOutcome => uint256)) public sellPrices;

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
     * @notice Initializes contract, assigns roles, initializes state variables and sets signer.
     * @param defaultAsset_ Address of the asset token.
     * @param caller Address of the caller.
     * @param signer_ Address of the signer.
     * @param entryPoint_ Address of the entry point.
     */
    function initialize(
        IERC20 defaultAsset_,
        address caller,
        address signer_,
        IEntryPoint entryPoint_
    ) external initializer {
        __EIP712_init(EIP712_NAME, EIP712_VERSION);
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        __AccessControl_init();
        __Pausable_init();

        if (
            address(defaultAsset_) == address(0) ||
            caller == address(0) ||
            signer_ == address(0) ||
            address(entryPoint_) == address(0)
        ) {
            revert InvalidAddress();
        }

        _updateAsset(defaultAsset_);
        _updateEntryPoint(entryPoint_);

        _setRoleAdmin(OWNER_ROLE, OWNER_ROLE);
        _setRoleAdmin(CALLER_ROLE, OWNER_ROLE);
        _setRoleAdmin(OPERATOR_ROLE, OWNER_ROLE);

        _grantRole(OWNER_ROLE, msg.sender);
        _grantRole(CALLER_ROLE, caller);
        _grantRole(OPERATOR_ROLE, address(entryPoint_));

        _updateSigner(signer_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IPokerMarket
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
    ) external whenPaused onlyRole(CALLER_ROLE) {
        GameData memory game = gameData[gameIndex];

        bytes32 structHash = keccak256(
            abi.encode(
                FINALIZE_ROUND_TYPEHASH,
                player1BuyPrice,
                player2BuyPrice,
                player3BuyPrice,
                pushBuyPrice,
                player1SellPrice,
                player2SellPrice,
                player3SellPrice,
                pushSellPrice,
                gameIndex,
                game.roundIndex,
                msg.sender
            )
        );

        _validateSignature(structHash, signature);

        (uint256 randomnessRound, bytes32 roundRandomness) = _resolveRoundRandomness(beaconSignature);

        gameData[gameIndex].roundStartTime = block.timestamp;

        buyPrices[gameIndex][GameOutcome.PLAYER1] = player1BuyPrice;
        buyPrices[gameIndex][GameOutcome.PLAYER2] = player2BuyPrice;
        buyPrices[gameIndex][GameOutcome.PLAYER3] = player3BuyPrice;
        buyPrices[gameIndex][GameOutcome.PUSH] = pushBuyPrice;
        sellPrices[gameIndex][GameOutcome.PLAYER1] = player1SellPrice;
        sellPrices[gameIndex][GameOutcome.PLAYER2] = player2SellPrice;
        sellPrices[gameIndex][GameOutcome.PLAYER3] = player3SellPrice;
        sellPrices[gameIndex][GameOutcome.PUSH] = pushSellPrice;

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.restore(asset, marketId);

        emit FinalizeRound({
            gameIndex: gameIndex,
            roundIndex: gameData[gameIndex].roundIndex++,
            randomnessRound: randomnessRound,
            randomness: roundRandomness
        });

        _unpause();
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function finalizeGame(
        GameOutcome gameOutcome,
        bytes memory serverSeed,
        bytes32 finalRandomness,
        bytes memory beaconSignature,
        bytes memory signature
    ) external whenPaused onlyRole(CALLER_ROLE) {
        GameData memory game = gameData[gameIndex];

        if (game.isFinalized) {
            revert GameAlreadyFinalized();
        }

        bytes32 structHash = keccak256(
            abi.encode(FINALIZE_GAME_TYPEHASH, gameOutcome, finalRandomness, gameIndex, game.roundIndex, msg.sender)
        );

        _validateSignature(structHash, signature);

        if (game.encryptedSalt == bytes32(0)) {
            revert InvalidGameIndex();
        }

        if (game.encryptedSalt != keccak256(serverSeed)) {
            revert InvalidSalt();
        }

        // The river is dealt from the round the closing `pause` pinned, so it is verified like any other street.
        (uint256 randomnessRound, bytes32 roundRandomness) = _resolveRoundRandomness(beaconSignature);
        bytes32 randomness = gameData[gameIndex].randomness;

        if (_combineRandomness(serverSeed, randomness) != finalRandomness) {
            revert InvalidRandomness();
        }

        // Set price of winning outcome to 1, others to 0
        sellPrices[gameIndex][GameOutcome.PLAYER1] = gameOutcome == GameOutcome.PLAYER1 ? WIN_PRICE : LOSE_PRICE;
        sellPrices[gameIndex][GameOutcome.PLAYER2] = gameOutcome == GameOutcome.PLAYER2 ? WIN_PRICE : LOSE_PRICE;
        sellPrices[gameIndex][GameOutcome.PLAYER3] = gameOutcome == GameOutcome.PLAYER3 ? WIN_PRICE : LOSE_PRICE;
        sellPrices[gameIndex][GameOutcome.PUSH] = gameOutcome == GameOutcome.PUSH ? WIN_PRICE : LOSE_PRICE;

        buyPrices[gameIndex][GameOutcome.PLAYER1] = 0;
        buyPrices[gameIndex][GameOutcome.PLAYER2] = 0;
        buyPrices[gameIndex][GameOutcome.PLAYER3] = 0;
        buyPrices[gameIndex][GameOutcome.PUSH] = 0;

        gameData[gameIndex].unencryptedSalt = serverSeed;
        gameData[gameIndex].isFinalized = true;

        emit FinalRandomnessRound({ gameIndex: gameIndex, randomnessRound: randomnessRound, randomness: roundRandomness });

        emit RevealServerSeed({
            gameIndex: gameIndex,
            serverSeed: serverSeed,
            randomness: randomness,
            finalRandomness: finalRandomness
        });

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.restore(asset, marketId);
        entryPoint.dequeue(marketId);

        uint256 finalizedGame = gameIndex++;

        emit FinalizeGame({ gameOutcome: gameOutcome, finalizedGame: finalizedGame, currentGame: gameIndex });

        _unpause();
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function voidGame() external whenPaused nonReentrant {
        GameData storage game = gameData[gameIndex];
        uint256 randomnessRound = game.randomnessRound;

        if (randomnessRound == 0 || !_beaconTimedOut(randomnessRound)) {
            revert BeaconNotTimedOut();
        }

        buyPrices[gameIndex][GameOutcome.PLAYER1] = 0;
        buyPrices[gameIndex][GameOutcome.PLAYER2] = 0;
        buyPrices[gameIndex][GameOutcome.PLAYER3] = 0;
        buyPrices[gameIndex][GameOutcome.PUSH] = 0;

        game.isFinalized = true;
        game.randomnessRound = 0;

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.restore(asset, marketId);
        entryPoint.dequeue(marketId);

        uint256 voidedGame = gameIndex++;

        emit VoidGame({ gameIndex: voidedGame, randomnessRound: randomnessRound });

        _unpause();
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function forceFinalizeGame() external onlyRole(OWNER_ROLE) {
        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.restore(asset, marketId);
        entryPoint.dequeue(marketId);

        gameData[gameIndex].isFinalized = true;
        uint256 finalizedGame = gameIndex++;

        emit ForceFinalizeGame({ finalizedGame: finalizedGame, currentGame: gameIndex });

        _unpause();
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function buy(
        GameOutcome gameOutcome,
        uint256 amount,
        bytes32 encryptedSalt,
        bytes memory signature,
        uint256 deadline
    ) external nonReentrant whenNotPaused {
        GameData memory game = gameData[gameIndex];

        bytes32 structHash = keccak256(
            abi.encode(
                BUY_TYPEHASH,
                gameOutcome,
                encryptedSalt,
                amount,
                gameIndex,
                deadline,
                game.roundIndex,
                msg.sender
            )
        );

        _validateSignature(structHash, signature);

        if (game.roundStartTime == 0) {
            gameData[gameIndex].roundStartTime = block.timestamp;
        } else {
            if (block.timestamp > deadline) {
                revert RoundCutoffExceeded();
            }
        }

        UserBet storage bet = userBets[msg.sender][gameIndex];

        if (bet.user == address(0)) {
            bet.user = msg.sender;
            bet.gameIndex = gameIndex;
        }

        // First Round. Opening a game commits the server seed — `encryptedSalt` is `keccak256(serverSeed)`, and it
        // reaches here inside a signer-authorized quote, so the committed value is the server's even though a user
        // relays it.
        if (game.encryptedSalt == bytes32(0)) {
            if (encryptedSalt == bytes32(0)) {
                revert InvalidBytes();
            }

            gameData[gameIndex].encryptedSalt = encryptedSalt;

            buyPrices[gameIndex][GameOutcome.PLAYER1] = PLAYER1_PRICE;
            buyPrices[gameIndex][GameOutcome.PLAYER2] = PLAYER2_PRICE;
            buyPrices[gameIndex][GameOutcome.PLAYER3] = PLAYER3_PRICE;
            buyPrices[gameIndex][GameOutcome.PUSH] = PUSH_PRICE;

            sellPrices[gameIndex][GameOutcome.PLAYER1] = PLAYER1_PRICE;
            sellPrices[gameIndex][GameOutcome.PLAYER2] = PLAYER2_PRICE;
            sellPrices[gameIndex][GameOutcome.PLAYER3] = PLAYER3_PRICE;
            sellPrices[gameIndex][GameOutcome.PUSH] = PUSH_PRICE;
        }

        if (buyPrices[gameIndex][gameOutcome] == 0) {
            revert OutcomeNotTradable();
        }

        bytes memory queryCallback = abi.encodeWithSelector(this.isActive.selector, gameIndex);

        (uint256 processedAmount, , uint256 originalAmount) = entryPoint.enter(
            asset,
            msg.sender,
            amount,
            DEFAULT_ITERATIONS,
            queryCallback
        );
        uint256 fee = originalAmount - processedAmount;

        uint256 shares = userAmountToShares(gameOutcome, processedAmount);

        if (shares == 0) {
            revert InvalidAmount();
        }

        bet.userShares[gameOutcome] += shares;

        gameData[gameIndex].totalShares += shares;

        emit Buy({
            user: msg.sender,
            gameIndex: gameIndex,
            gameOutcome: gameOutcome,
            amountBeforeFees: originalAmount,
            amountAfterFees: processedAmount,
            fees: fee,
            shares: shares
        });
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function sell(
        GameOutcome gameOutcome,
        uint256 index,
        uint256 deadline,
        bytes memory signature
    ) external nonReentrant whenNotPaused {
        if (userBets[msg.sender][index].userShares[gameOutcome] == 0) {
            revert InvalidAmount();
        }

        if (!gameData[index].isFinalized) {
            if (block.timestamp > deadline) {
                revert RoundCutoffExceeded();
            }

            bytes32 structHash = keccak256(
                abi.encode(SELL_TYPEHASH, gameOutcome, index, deadline, gameData[index].roundIndex, msg.sender)
            );

            _validateSignature(structHash, signature);
        }

        uint256 shares = userBets[msg.sender][index].userShares[gameOutcome];

        uint256 amount = userSharesToAmount(gameOutcome, shares, index);

        gameData[index].totalShares -= shares;

        userBets[msg.sender][index].userShares[gameOutcome] = 0;

        if (amount != 0) {
            entryPoint.settle(asset, msg.sender, PositionState.PROFIT, amount);
        }

        emit Sell({ user: msg.sender, gameIndex: index, gameOutcome: gameOutcome, amount: amount, shares: shares });
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function updateAsset(IERC20 newAsset) external onlyRole(OWNER_ROLE) {
        if (address(newAsset) == address(0) || address(newAsset) == address(asset)) {
            revert InvalidAddress();
        }

        emit UpdateAsset({ newAsset: address(newAsset), oldAsset: address(asset) });

        _updateAsset(newAsset);
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function updateSigner(address newSigner) external onlyRole(OWNER_ROLE) {
        if (newSigner == address(0) || newSigner == signer) {
            revert InvalidAddress();
        }

        emit UpdateSigner({ newSigner: newSigner, oldSigner: signer });

        _updateSigner(newSigner);
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(OWNER_ROLE) {
        if (address(newEntryPoint) == address(0) || address(newEntryPoint) == address(entryPoint)) {
            revert InvalidAddress();
        }

        emit UpdateEntryPoint({ newEntryPoint: address(newEntryPoint), oldEntryPoint: address(entryPoint) });

        _updateEntryPoint(newEntryPoint);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function playmarketsEnterCallback(
        IERC20 asset_,
        address from,
        uint256 assets,
        uint256
    ) external onlyRole(OPERATOR_ROLE) {
        asset_.safeTransferFrom(from, msg.sender, assets * DEFAULT_ITERATIONS);
    }

    /**
     * @inheritdoc IPlaymarketsEnterCallback
     */
    function rainEnterCallback(
        IERC20 asset_,
        address from,
        uint256 assets,
        uint256
    ) external onlyRole(OPERATOR_ROLE) {
        asset_.safeTransferFrom(from, msg.sender, assets * DEFAULT_ITERATIONS);
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function pause() external onlyRole(CALLER_ROLE) {
        _pause();

        // One pin per betting round.
        if (gameData[gameIndex].randomnessRound != 0) {
            return;
        }

        // Buying has just stopped, so a round published after this moment cannot have been known to anyone,
        // this contract's operator included, while bets for it were still open.
        uint256 randomnessRound = _roundAfter(block.timestamp);

        gameData[gameIndex].randomnessRound = randomnessRound;

        emit TargetRandomnessRound({
            gameIndex: gameIndex,
            randomnessRound: randomnessRound,
            publishTime: _roundTime(randomnessRound)
        });
    }

    /**
     * @inheritdoc IPokerMarket
     * @dev Reverts while a round is pinned, so only finalizing reopens trading.
     */
    function unpause() external onlyRole(CALLER_ROLE) {
        if (gameData[gameIndex].randomnessRound != 0) {
            revert RandomnessRoundPinned();
        }

        _unpause();
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function isActive(uint256 gameIndex_) public view returns (bool) {
        return !gameData[gameIndex_].isFinalized;
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function userAmountToShares(GameOutcome gameOutcome, uint256 amount) public view returns (uint256) {
        return (amount * DECIMALS_MULTIPLIER) / buyPrices[gameIndex][gameOutcome];
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function userSharesToAmount(GameOutcome gameOutcome, uint256 shares, uint256 index) public view returns (uint256) {
        return (shares * sellPrices[index][gameOutcome]) / DECIMALS_MULTIPLIER;
    }

    /**
     * @inheritdoc IPokerMarket
     */
    function getUserShares(address user, uint256 gameIndex_, GameOutcome gameOutcome) public view returns (uint256) {
        return userBets[user][gameIndex_].userShares[gameOutcome];
    }

    /**
     * @dev Verifies the current round's beacon signature and chains its value into the game's randomness.
     *
     * Split out of `finalizeRound` to keep that function within the stack.
     *
     * @param beaconSignature Signature of the round's beacon round, a 64 byte G1 point.
     * @return randomnessRound Beacon round that was verified.
     * @return roundRandomness Value of that beacon round.
     */
    function _resolveRoundRandomness(
        bytes memory beaconSignature
    ) internal returns (uint256 randomnessRound, bytes32 roundRandomness) {
        GameData storage game = gameData[gameIndex];

        randomnessRound = game.randomnessRound;

        // Verified here rather than taken on trust: the cards this round deals come out of it.
        roundRandomness = _verifyRandomness(randomnessRound, beaconSignature);

        // Chained, so the value the game settles against commits to every round that came before.
        game.randomness = keccak256(abi.encode(game.randomness, roundRandomness));

        // Lets the next `pause` pin a fresh round.
        game.randomnessRound = 0;
    }

    /**
     * @dev Updates the asset.
     * @param newAsset Address of the new asset.
     */
    function _updateAsset(IERC20 newAsset) internal {
        asset = newAsset;
    }

    /**
     * @dev Updates the signer address.
     * @param newSigner Address of the new signer.
     */
    function _updateSigner(address newSigner) internal {
        signer = newSigner;
    }

    /**
     * @dev Updates the entry point.
     * @param newEntryPoint Address of the new entry point.
     */
    function _updateEntryPoint(IEntryPoint newEntryPoint) internal {
        entryPoint = newEntryPoint;
    }

    /**
     * @dev Validates an EIP-712 signature against the authorized signer.
     * @param structHash Keccak256 hash of the EIP-712 typed structured data.
     * @param signature Signature to verify.
     */
    function _validateSignature(bytes32 structHash, bytes memory signature) internal view {
        bytes32 digest = EIP712Upgradeable._hashTypedDataV4(structHash);
        address recoveredSigner = ECDSA.recover(digest, signature);

        if (recoveredSigner != signer) {
            revert IncorrectSignatureRecovery();
        }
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
    function _authorizeUpgrade(address newImplementation) internal view override onlyRole(OWNER_ROLE) {
        if (newImplementation == address(0)) {
            revert InvalidAddress();
        }
    }
}
