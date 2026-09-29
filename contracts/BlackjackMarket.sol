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

import { IBlackjackMarket, IMarket } from "./interfaces/IBlackjackMarket.sol";
import { IEntryPoint } from "./interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "./interfaces/IPlaymarketsEnterCallback.sol";
import {
    _CALLER_ROLE,
    _OPERATOR_ROLE,
    _OWNER_ROLE,
    _DEFAULT_ITERATIONS
} from "./shared/Constants.sol";
import { IncorrectSignatureRecovery, InvalidAddress, InvalidAmount } from "./shared/Errors.sol";
import { PositionState } from "./shared/Types.sol";
import { DrandBeacon } from "./utils/DrandBeacon.sol";

/**
 * @title BlackjackMarket
 * @author Playmarkets Team
 * @notice Blackjack market contract.
 */
contract BlackjackMarket is
    IBlackjackMarket,
    DrandBeacon,
    ReentrancyGuardUpgradeable,
    UUPSUpgradeable,
    AccessControlUpgradeable,
    EIP712Upgradeable,
    PausableUpgradeable
{
    using SafeERC20 for IERC20;
    using ECDSA for bytes32;

    /* ========================== STATE VARIABLES ========================== */

    /// @notice Player price at game start.
    uint256 public constant PLAYER_PRICE = 0.42 ether;

    /// @notice Dealer price at game start.
    uint256 public constant DEALER_PRICE = 0.50 ether;

    /// @notice Push price at game start.
    uint256 public constant PUSH_PRICE = 0.08 ether;

    /// @notice Winner price at game end.
    uint256 public constant WIN_PRICE = 1 ether;

    /// @notice Loser price at game end.
    uint256 public constant LOSE_PRICE = 0;

    /// @dev Token decimals multiplier.
    uint256 internal constant DECIMALS_MULTIPLIER = 1e18;

    // keccak256("Buy(uint8 gameOutcome,bytes32 encryptedSalt,uint256 amount,uint256 gameIndex,uint256 deadline,uint256 roundIndex,address user)")
    /// @dev Buy typehash.
    bytes32 internal constant BUY_TYPEHASH = 0x308c04378c040496e7d82b97c6f6efe05d1af02ffaa270af27927c86ee9a784c;

    // keccak256("Sell(uint8 gameOutcome,uint256 index,uint256 deadline,uint256 roundIndex,address user)")
    /// @dev Sell typehash.
    bytes32 internal constant SELL_TYPEHASH = 0xc96518e9e10f5983726ade6b403c40db1e465f9bfefaa0d9c22abf35553bcac9;

    // keccak256("FinalizeRound(uint256 playerBuyPrice,uint256 dealerBuyPrice,uint256 pushBuyPrice,uint256 playerSellPrice,uint256 dealerSellPrice,uint256 pushSellPrice,uint256 gameIndex,uint256 roundIndex,address user)")
    /// @dev Finalize Round typehash.
    bytes32 internal constant FINALIZE_ROUND_TYPEHASH =
        0x09aabd839960be000069600c0796461ee469b91648e861dab98aec0a48a490b4;

    // keccak256("FinalizeGame(uint8 gameOutcome,bytes32 finalRandomness,uint256 gameIndex,uint256 roundIndex,address user)")
    /// @dev Finalize Game typehash.
    bytes32 internal constant FINALIZE_GAME_TYPEHASH =
        0x408dee07d527edbc9b8a9d663caf4675e38e9ce72cabf7101437c351eb8ad80e;

    /// @custom:deprecated Unused. Kept for storage layout compatibility.
    /// @custom:oz-renamed-from reservoir
    address public __deprecated_reservoir;

    /// @notice ERC20 asset used to open positions and for payouts.
    IERC20 public defaultAsset;

    /// @custom:deprecated Unused. Kept for storage layout compatibility.
    /// @custom:oz-renamed-from rng
    address public __deprecated_rng;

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

    /// @custom:deprecated Unused. Kept for storage layout compatibility.
    /// @custom:oz-renamed-from conduit
    address public __deprecated_conduit;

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
        __ReentrancyGuard_init();
        __UUPSUpgradeable_init();
        __EIP712_init("Blackjack", "1");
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

        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_CALLER_ROLE, _OWNER_ROLE);
        _setRoleAdmin(_OPERATOR_ROLE, _OWNER_ROLE);

        _grantRole(_OWNER_ROLE, msg.sender);
        _grantRole(_CALLER_ROLE, caller);
        _grantRole(_OPERATOR_ROLE, address(entryPoint_));

        _updateSigner(signer_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IBlackjackMarket
     */
    function finalizeRound(
        uint256 playerBuyPrice,
        uint256 dealerBuyPrice,
        uint256 pushBuyPrice,
        uint256 playerSellPrice,
        uint256 dealerSellPrice,
        uint256 pushSellPrice,
        bytes memory beaconSignature,
        bytes memory signature
    ) external whenPaused onlyRole(_CALLER_ROLE) {
        GameData memory game = gameData[gameIndex];

        bytes32 structHash = keccak256(
            abi.encode(
                FINALIZE_ROUND_TYPEHASH,
                playerBuyPrice,
                dealerBuyPrice,
                pushBuyPrice,
                playerSellPrice,
                dealerSellPrice,
                pushSellPrice,
                gameIndex,
                game.roundIndex,
                msg.sender
            )
        );

        _validateSignature(structHash, signature);

        (uint256 randomnessRound, bytes32 roundRandomness) = _resolveRoundRandomness(beaconSignature);

        gameData[gameIndex].roundStartTime = block.timestamp;

        buyPrices[gameIndex][GameOutcome.PLAYER] = playerBuyPrice;
        buyPrices[gameIndex][GameOutcome.DEALER] = dealerBuyPrice;
        buyPrices[gameIndex][GameOutcome.PUSH] = pushBuyPrice;
        sellPrices[gameIndex][GameOutcome.PLAYER] = playerSellPrice;
        sellPrices[gameIndex][GameOutcome.DEALER] = dealerSellPrice;
        sellPrices[gameIndex][GameOutcome.PUSH] = pushSellPrice;

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.restore(defaultAsset, marketId);

        emit FinalizeRound({
            gameIndex: gameIndex,
            roundIndex: gameData[gameIndex].roundIndex++,
            randomnessRound: randomnessRound,
            randomness: roundRandomness
        });

        _unpause();
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function finalizeGame(
        GameOutcome gameOutcome,
        bytes memory unencryptedSalt,
        bytes32 finalRandomness,
        bytes memory beaconSignature,
        bytes memory signature
    ) external whenPaused onlyRole(_CALLER_ROLE) {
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

        if (game.encryptedSalt != keccak256(unencryptedSalt)) {
            revert InvalidSalt();
        }

        // The last card is dealt from the round the closing `pause` pinned, so it is verified like any other.
        (uint256 randomnessRound, bytes32 roundRandomness) = _resolveRoundRandomness(beaconSignature);

        if (_combineRandomness(unencryptedSalt, gameData[gameIndex].randomness) != finalRandomness) {
            revert InvalidRandomness();
        }

        // Set price winning outcome to 1, others to 0
        sellPrices[gameIndex][GameOutcome.PLAYER] = gameOutcome == GameOutcome.PLAYER ? WIN_PRICE : LOSE_PRICE;
        sellPrices[gameIndex][GameOutcome.DEALER] = gameOutcome == GameOutcome.DEALER ? WIN_PRICE : LOSE_PRICE;
        sellPrices[gameIndex][GameOutcome.PUSH] = gameOutcome == GameOutcome.PUSH ? WIN_PRICE : LOSE_PRICE;

        buyPrices[gameIndex][GameOutcome.PLAYER] = 0;
        buyPrices[gameIndex][GameOutcome.DEALER] = 0;
        buyPrices[gameIndex][GameOutcome.PUSH] = 0;

        gameData[gameIndex].unencryptedSalt = unencryptedSalt;
        gameData[gameIndex].isFinalized = true;

        emit FinalRandomnessRound({ gameIndex: gameIndex, randomnessRound: randomnessRound, randomness: roundRandomness });

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.dequeue(marketId);

        uint256 finalizedGame = gameIndex++;

        emit FinalizeGame({ gameOutcome: gameOutcome, finalizedGame: finalizedGame, currentGame: gameIndex });

        _unpause();
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function voidGame() external whenPaused nonReentrant {
        GameData storage game = gameData[gameIndex];
        uint256 randomnessRound = game.randomnessRound;

        if (randomnessRound == 0 || !_beaconTimedOut(randomnessRound)) {
            revert BeaconNotTimedOut();
        }

        buyPrices[gameIndex][GameOutcome.PLAYER] = 0;
        buyPrices[gameIndex][GameOutcome.DEALER] = 0;
        buyPrices[gameIndex][GameOutcome.PUSH] = 0;

        game.isFinalized = true;
        game.randomnessRound = 0;

        bytes memory marketId = abi.encodeWithSelector(this.isActive.selector, gameIndex);
        entryPoint.dequeue(marketId);

        uint256 voidedGame = gameIndex++;

        emit VoidGame({ gameIndex: voidedGame, randomnessRound: randomnessRound });

        _unpause();
    }

    /**
     * @inheritdoc IBlackjackMarket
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

        // First Round
        if (game.encryptedSalt == bytes32(0)) {
            if (encryptedSalt == bytes32(0)) {
                revert InvalidBytes();
            }

            gameData[gameIndex].encryptedSalt = encryptedSalt;

            buyPrices[gameIndex][GameOutcome.PLAYER] = PLAYER_PRICE;
            buyPrices[gameIndex][GameOutcome.DEALER] = DEALER_PRICE;
            buyPrices[gameIndex][GameOutcome.PUSH] = PUSH_PRICE;

            sellPrices[gameIndex][GameOutcome.PLAYER] = PLAYER_PRICE;
            sellPrices[gameIndex][GameOutcome.DEALER] = DEALER_PRICE;
            sellPrices[gameIndex][GameOutcome.PUSH] = PUSH_PRICE;
        }

        bytes memory queryCallback = abi.encodeWithSelector(this.isActive.selector, gameIndex);

        (uint256 processedAmount, , uint256 originalAmount) = entryPoint.enter(
            defaultAsset,
            msg.sender,
            amount,
            _DEFAULT_ITERATIONS,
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
     * @inheritdoc IBlackjackMarket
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
        entryPoint.settle(defaultAsset, msg.sender, PositionState.PROFIT, amount);

        emit Sell({ user: msg.sender, gameIndex: index, gameOutcome: gameOutcome, amount: amount, shares: shares });
    }

    /**
     * @inheritdoc IMarket
     */
    function pause() external onlyRole(_CALLER_ROLE) {
        _pause();

        // One pin per betting round.
        if (gameData[gameIndex].randomnessRound != 0) {
            return;
        }

        uint256 randomnessRound = _roundAfter(block.timestamp);

        gameData[gameIndex].randomnessRound = randomnessRound;

        emit TargetRandomnessRound({
            gameIndex: gameIndex,
            randomnessRound: randomnessRound,
            publishTime: _roundTime(randomnessRound)
        });
    }

    /**
     * @inheritdoc IMarket
     * @dev Reverts while a round is pinned, so only finalizing reopens trading.
     */
    function unpause() external onlyRole(_CALLER_ROLE) {
        if (gameData[gameIndex].randomnessRound != 0) {
            revert RandomnessRoundPinned();
        }

        _unpause();
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function updateDefaultAsset(IERC20 newAsset) external onlyRole(_OWNER_ROLE) {
        if (address(newAsset) == address(0) || address(newAsset) == address(defaultAsset)) {
            revert InvalidAddress();
        }

        emit UpdateAsset({ newAsset: address(newAsset), oldAsset: address(defaultAsset) });

        _updateAsset(newAsset);
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function updateSigner(address newSigner) external onlyRole(_OWNER_ROLE) {
        if (newSigner == address(0) || newSigner == signer) {
            revert InvalidAddress();
        }

        emit UpdateSigner({ newSigner: newSigner, oldSigner: signer });

        _updateSigner(newSigner);
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(_OWNER_ROLE) {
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
     * @inheritdoc IBlackjackMarket
     */
    function isActive(uint256 gameIndex_) public view returns (bool) {
        return !gameData[gameIndex_].isFinalized;
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function userAmountToShares(GameOutcome gameOutcome, uint256 amount) public view returns (uint256) {
        return (amount * DECIMALS_MULTIPLIER) / buyPrices[gameIndex][gameOutcome];
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function userSharesToAmount(GameOutcome gameOutcome, uint256 shares, uint256 index) public view returns (uint256) {
        return (shares * sellPrices[index][gameOutcome]) / DECIMALS_MULTIPLIER;
    }

    /**
     * @inheritdoc IBlackjackMarket
     */
    function getUserShares(address user, uint256 gameIndex_, GameOutcome gameOutcome) public view returns (uint256) {
        return userBets[user][gameIndex_].userShares[gameOutcome];
    }

    /**
     * @dev Verifies the pinned round's beacon signature, chains its value into the game's randomness and clears
     * the pin.
     * @param beaconSignature Signature of the pinned beacon round, a 64 byte G1 point.
     * @return randomnessRound Beacon round that was verified.
     * @return roundRandomness Value of that beacon round.
     */
    function _resolveRoundRandomness(
        bytes memory beaconSignature
    ) internal returns (uint256 randomnessRound, bytes32 roundRandomness) {
        GameData storage game = gameData[gameIndex];

        randomnessRound = game.randomnessRound;
        roundRandomness = _verifyRandomness(randomnessRound, beaconSignature);

        // Chained, so the value the game settles against commits to every round that came before.
        game.randomness = keccak256(abi.encode(game.randomness, roundRandomness));

        // Lets the next `pause` pin a fresh round.
        game.randomnessRound = 0;
    }

    /**
     * @dev Validates an EIP-712 signature against the authorized signer.
     * @param structHash Keccak256 hash of the EIP-712 typed structured data.
     * @param signature Signature to verify.
     */
    function _validateSignature(bytes32 structHash, bytes memory signature) internal view {
        bytes32 digest = EIP712Upgradeable._hashTypedDataV4(structHash);
        address recoveredSigner = digest.recover(signature);

        if (recoveredSigner != signer) {
            revert IncorrectSignatureRecovery();
        }
    }

    /**
     * @dev Updates the asset.
     * @param newAsset Address of the new asset.
     */
    function _updateAsset(IERC20 newAsset) internal {
        defaultAsset = newAsset;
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
