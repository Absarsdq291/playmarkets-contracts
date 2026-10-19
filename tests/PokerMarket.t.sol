// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { HoldemMarket } from "../contracts/HoldemMarket.sol";
import { IDrandBeacon } from "../contracts/interfaces/IDrandBeacon.sol";
import { IEntryPoint } from "../contracts/interfaces/IEntryPoint.sol";
import { IPokerMarket } from "../contracts/interfaces/IPokerMarket.sol";
import { IPlaymarketsEnterCallback } from "../contracts/interfaces/IPlaymarketsEnterCallback.sol";

contract MockToken is ERC20("Mock", "MCK") {
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev Just enough entry point for a market to run: pulls funds in on `enter`, no fees, no-ops otherwise.
contract MockEntryPoint {
    /// @dev Mirrors `Reservoir.disburse`, which refuses to pay out nothing.
    error ZeroSettlement();

    uint256 public settleCount;

    function enter(IERC20 asset, address from, uint256 assets, uint256 iterations, bytes memory)
        external
        returns (uint256, uint256, uint256)
    {
        IPlaymarketsEnterCallback(msg.sender).playmarketsEnterCallback(asset, from, assets, iterations);
        return (assets, assets * iterations, assets);
    }

    function settle(IERC20, address, uint8, uint256 settlement) external {
        if (settlement == 0) {
            revert ZeroSettlement();
        }

        settleCount++;
    }

    /// @dev Restores per market id, i.e. per game, the way the entry point keys its entries.
    mapping(bytes32 marketId => uint256 count) public restores;

    function restore(IERC20, bytes memory marketId) external {
        restores[keccak256(marketId)]++;
    }

    function dequeue(bytes memory) external {}
}

/// @dev Drives the drand path of the poker markets end to end. `OmahaMarket` is byte for byte the same code.
contract PokerMarketTest is Test {
    /// @dev Live evmnet round 1000000.
    uint256 private constant ROUND = 1_000_000;
    bytes private constant ROUND_SIGNATURE =
        hex"139a803860ff6d842b822b8b37eaeccc4e278dd44440535a976530a1a503e85e11d84b824f18e608a85e627e6b1b08322060cbcf7eca1ea78489252907e8473a";
    bytes32 private constant ROUND_RANDOMNESS = 0x4da14d73e62d0c909d143e61a2adce866f6be3e7a9d58b1e32a95c87e780569c;

    /// @dev evmnet round 1, a valid signature for the wrong round.
    bytes private constant OTHER_ROUND_SIGNATURE =
        hex"11f812d738a36b2210dc88c2d635ad8039588205f42445d6de09e6530165c3462a23aca348c84badcf8df5321ac24577b7963d5b0d780bc4626baedb45cde373";

    /// @dev Live evmnet round 1000010, standing in for the river.
    uint256 private constant RIVER_ROUND = 1_000_010;
    bytes private constant RIVER_SIGNATURE =
        hex"2a5970bfc20c72b8a10d50328853c4bad36bbec9d7fd2b2070ec43b31540d81f029e075346191051c403353beaae54af136c92dbfa9a482de27b113c60b92912";
    bytes32 private constant RIVER_RANDOMNESS = 0x17a68b00c959b39e2461469c437652f48b889b8bf2c1f37a8713d6dc4f62c57e;

    /// @dev Last moment at which a pause still pins `ROUND`, i.e. two periods before it publishes.
    uint256 private constant PAUSE_TIME = 1_727_521_075 + (ROUND - 3) * 3;

    /// @dev Last moment at which a pause still pins `RIVER_ROUND`.
    uint256 private constant RIVER_PAUSE_TIME = 1_727_521_075 + (RIVER_ROUND - 3) * 3;

    bytes private constant SEED = "server seed";

    HoldemMarket private market;
    MockToken private token;
    MockEntryPoint private entryPoint;

    address private caller = makeAddr("caller");
    address private user = makeAddr("user");
    address private signer;
    uint256 private signerKey;

    function setUp() public {
        (signer, signerKey) = makeAddrAndKey("signer");

        token = new MockToken();
        entryPoint = new MockEntryPoint();

        market = HoldemMarket(
            address(
                new ERC1967Proxy(
                    address(new HoldemMarket()),
                    abi.encodeCall(
                        HoldemMarket.initialize,
                        (IERC20(address(token)), caller, signer, IEntryPoint(address(entryPoint)))
                    )
                )
            )
        );

        token.mint(user, 100 ether);
        vm.prank(user);
        token.approve(address(market), type(uint256).max);

        vm.warp(PAUSE_TIME - 60);
        _buy();

        vm.warp(PAUSE_TIME);
        vm.prank(caller);
        market.pause();
    }

    function test_pause_targetsRoundAfterBettingCloses() public view {
        (, , , , , , uint256 randomnessRound, ) = market.gameData(0);
        assertEq(randomnessRound, ROUND);
        assertGe(market.drandRoundTime(ROUND), block.timestamp + market.MARGIN_ROUNDS() * market.DRAND_PERIOD());
    }

    function test_fullGame_settlesAgainstVerifiedBeaconRound() public {
        _finalizeRound(ROUND_SIGNATURE);

        bytes32 randomness = keccak256(abi.encode(bytes32(0), ROUND_RANDOMNESS));
        (, , , , , uint256 roundIndex, , bytes32 stored) = market.gameData(0);
        assertEq(stored, randomness);
        assertEq(roundIndex, 1);

        vm.warp(RIVER_PAUSE_TIME);
        vm.prank(caller);
        market.pause();

        // The river's round is chained in by `finalizeGame` itself.
        randomness = keccak256(abi.encode(randomness, RIVER_RANDOMNESS));
        _finalizeGame(keccak256(abi.encode(SEED, randomness)), 1, RIVER_SIGNATURE);

        (, , , , , , uint256 randomnessRound, bytes32 settled) = market.gameData(0);
        assertEq(settled, randomness);
        assertEq(randomnessRound, 0);
        assertTrue(!market.isActive(0));
        assertEq(market.gameIndex(), 1);

        // Once per round: the first by `finalizeRound`, the river's by `finalizeGame`.
        assertEq(_restores(0), 2, "every round restored");
    }

    function test_unpause_revertsWhileRoundPinned() public {
        vm.expectRevert(IDrandBeacon.RandomnessRoundPinned.selector);
        vm.prank(caller);
        market.unpause();
    }

    function test_finalizeRound_clearsPinnedRound() public {
        _finalizeRound(ROUND_SIGNATURE);

        (, , , , , , uint256 randomnessRound, ) = market.gameData(0);
        assertEq(randomnessRound, 0);

        vm.warp(block.timestamp + 30);
        vm.prank(caller);
        market.pause();

        (, , , , , , randomnessRound, ) = market.gameData(0);
        assertGt(randomnessRound, ROUND);
    }

    function test_finalizeRound_rejectsSignatureOfAnotherRound() public {
        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        _finalizeRound(OTHER_ROUND_SIGNATURE);
    }

    function test_finalizeGame_rejectsSignatureOfAnotherRound() public {
        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        _finalizeGame(keccak256(abi.encode(SEED, bytes32(0))), 0, OTHER_ROUND_SIGNATURE);
    }

    function test_voidGame_revertsBeforeTimeout() public {
        vm.warp(market.drandRoundTime(ROUND) + market.BEACON_TIMEOUT());
        vm.expectRevert(IDrandBeacon.BeaconNotTimedOut.selector);
        market.voidGame();
    }

    function test_voidGame_refundsAtLastPricesOnceBeaconTimesOut() public {
        vm.warp(market.drandRoundTime(ROUND) + market.BEACON_TIMEOUT() + 1);
        vm.prank(makeAddr("anyone"));
        market.voidGame();

        assertTrue(!market.isActive(0));
        assertTrue(!market.paused());
        assertEq(market.gameIndex(), 1);
        assertEq(market.sellPrices(0, IPokerMarket.GameOutcome.PLAYER1), market.PLAYER1_PRICE());
        assertEq(_restores(0), 1, "voided round restored");

        // A voided game sells without a signed quote, at the prices it was last posted at.
        vm.prank(user);
        market.sell(IPokerMarket.GameOutcome.PLAYER1, 0, 0, "");
        assertEq(market.getUserShares(user, 0, IPokerMarket.GameOutcome.PLAYER1), 0);
    }

    /// @dev The owner can end a stuck game, and the event lets the backend refund what rode on it.
    function test_forceFinalizeGame_emitsAndStartsTheNextGame() public {
        vm.prank(caller);
        vm.expectRevert();
        market.forceFinalizeGame();

        vm.expectEmit(address(market));
        emit IPokerMarket.ForceFinalizeGame({ finalizedGame: 0, currentGame: 1 });
        market.forceFinalizeGame();

        assertTrue(!market.isActive(0));
        assertTrue(!market.paused());
        assertEq(market.gameIndex(), 1);
        assertEq(_restores(0), 1, "force-finalized round restored");
    }

    /* ========================== DEAD OUTCOMES ========================== */

    /// @dev An outcome priced at zero can no longer win, so buying it reverts with a clear error rather than a
    /// division by zero.
    function test_buy_revertsOnAZeroPricedOutcome() public {
        _finalizeRound(ROUND_SIGNATURE, 0);

        vm.expectRevert(IPokerMarket.OutcomeNotTradable.selector);
        _buy(IPokerMarket.GameOutcome.PLAYER1, 1);

        // The other outcomes still trade.
        _buy(IPokerMarket.GameOutcome.PLAYER2, 1);
        assertGt(market.getUserShares(user, 0, IPokerMarket.GameOutcome.PLAYER2), 0);
    }

    /// @dev Shares worth nothing mid-round are cleared without asking the entry point to pay out zero.
    function test_sell_clearsWorthlessSharesMidRound() public {
        _finalizeRound(ROUND_SIGNATURE, 0);

        _sell(IPokerMarket.GameOutcome.PLAYER1, 1);

        assertEq(market.getUserShares(user, 0, IPokerMarket.GameOutcome.PLAYER1), 0);
        assertEq(entryPoint.settleCount(), 0, "no payout");
        (, , , uint256 totalShares, , , , ) = market.gameData(0);
        assertEq(totalShares, 0);
    }

    /// @dev Losing shares can be cleared once the game is settled, again without a payout.
    function test_sell_clearsLosingSharesAfterFinalize() public {
        _finalizeRound(ROUND_SIGNATURE, 0.25 ether);
        _buy(IPokerMarket.GameOutcome.PLAYER2, 1);

        vm.warp(RIVER_PAUSE_TIME);
        vm.prank(caller);
        market.pause();

        bytes32 randomness = keccak256(abi.encode(bytes32(0), ROUND_RANDOMNESS));
        randomness = keccak256(abi.encode(randomness, RIVER_RANDOMNESS));
        _finalizeGame(keccak256(abi.encode(SEED, randomness)), 1, RIVER_SIGNATURE);

        // PLAYER1 won, so the PLAYER2 shares are worth nothing.
        vm.prank(user);
        market.sell(IPokerMarket.GameOutcome.PLAYER2, 0, 0, "");
        assertEq(market.getUserShares(user, 0, IPokerMarket.GameOutcome.PLAYER2), 0);
        assertEq(entryPoint.settleCount(), 0, "no payout for the loser");

        // The winning shares still pay out.
        vm.prank(user);
        market.sell(IPokerMarket.GameOutcome.PLAYER1, 0, 0, "");
        assertEq(entryPoint.settleCount(), 1, "winner paid");
    }

    function _buy() private {
        _buy(IPokerMarket.GameOutcome.PLAYER1, 0);
    }

    function _buy(IPokerMarket.GameOutcome gameOutcome, uint256 roundIndex) private {
        uint256 deadline = block.timestamp + 100;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "Buy(uint8 gameOutcome,bytes32 encryptedSalt,uint256 amount,uint256 gameIndex,uint256 deadline,uint256 roundIndex,address user)"
                ),
                gameOutcome,
                keccak256(SEED),
                1 ether,
                uint256(0),
                deadline,
                roundIndex,
                user
            )
        );

        vm.prank(user);
        market.buy(gameOutcome, 1 ether, keccak256(SEED), _sign(structHash), deadline);
    }

    function _sell(IPokerMarket.GameOutcome gameOutcome, uint256 roundIndex) private {
        uint256 deadline = block.timestamp + 100;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Sell(uint8 gameOutcome,uint256 index,uint256 deadline,uint256 roundIndex,address user)"),
                gameOutcome,
                uint256(0),
                deadline,
                roundIndex,
                user
            )
        );

        vm.prank(user);
        market.sell(gameOutcome, 0, deadline, _sign(structHash));
    }

    function _finalizeRound(bytes memory beaconSignature) private {
        _finalizeRound(beaconSignature, 0.25 ether);
    }

    /// @dev Posts `player1Price` as PLAYER1's buy and sell price, and 0.25 for every other outcome.
    function _finalizeRound(bytes memory beaconSignature, uint256 player1Price) private {
        uint256 price = 0.25 ether;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "FinalizeRound(uint256 player1BuyPrice,uint256 player2BuyPrice,uint256 player3BuyPrice,uint256 pushBuyPrice,uint256 player1SellPrice,uint256 player2SellPrice,uint256 player3SellPrice,uint256 pushSellPrice,uint256 gameIndex,uint256 roundIndex,address user)"
                ),
                player1Price,
                price,
                price,
                price,
                player1Price,
                price,
                price,
                price,
                uint256(0),
                uint256(0),
                caller
            )
        );

        bytes memory signature = _sign(structHash);

        vm.prank(caller);
        market.finalizeRound(
            player1Price,
            price,
            price,
            price,
            player1Price,
            price,
            price,
            price,
            beaconSignature,
            signature
        );
    }

    function _finalizeGame(bytes32 finalRandomness, uint256 roundIndex, bytes memory beaconSignature) private {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "FinalizeGame(uint8 gameOutcome,bytes32 finalRandomness,uint256 gameIndex,uint256 roundIndex,address user)"
                ),
                IPokerMarket.GameOutcome.PLAYER1,
                finalRandomness,
                uint256(0),
                roundIndex,
                caller
            )
        );

        bytes memory signature = _sign(structHash);

        vm.prank(caller);
        market.finalizeGame(IPokerMarket.GameOutcome.PLAYER1, SEED, finalRandomness, beaconSignature, signature);
    }

    function _sign(bytes32 structHash) private view returns (bytes memory) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("HoldemMarket"),
                keccak256("1"),
                block.chainid,
                address(market)
            )
        );

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            signerKey,
            keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash))
        );

        return abi.encodePacked(r, s, v);
    }

    function _restores(uint256 gameIndex) private view returns (uint256) {
        return entryPoint.restores(keccak256(abi.encodeWithSelector(market.isActive.selector, gameIndex)));
    }
}
