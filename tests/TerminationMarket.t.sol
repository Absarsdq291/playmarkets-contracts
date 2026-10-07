// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { TerminationMarket } from "../contracts/TerminationMarket.sol";
import { IDrandBeacon } from "../contracts/interfaces/IDrandBeacon.sol";
import { IEntryPoint } from "../contracts/interfaces/IEntryPoint.sol";
import { IPlaymarketsEnterCallback } from "../contracts/interfaces/IPlaymarketsEnterCallback.sol";
import { ITerminationMarket } from "../contracts/interfaces/ITerminationMarket.sol";

contract CrashToken is ERC20("Mock", "MCK") {
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev Pulls funds in on `enter` with no fees, and records what the market settles and releases.
contract CrashEntryPoint {
    uint256 public lastSettlement;
    address public lastParticipant;
    bytes public lastRestored;
    bytes public lastDequeued;

    function enter(IERC20 asset, address from, uint256 assets, uint256 iterations, bytes memory)
        external
        returns (uint256, uint256, uint256)
    {
        IPlaymarketsEnterCallback(msg.sender).playmarketsEnterCallback(asset, from, assets, iterations);
        return (assets, assets * iterations, assets);
    }

    function settle(IERC20, address participant, uint8, uint256 settlement) external {
        lastParticipant = participant;
        lastSettlement = settlement;
    }

    function restore(IERC20, bytes memory marketId) external {
        lastRestored = marketId;
    }

    function dequeue(bytes memory marketId) external {
        lastDequeued = marketId;
    }
}

/// @dev Exposes the delay until the crash, which the market waits out before it can be finalized.
contract TerminationMarketHarness is TerminationMarket {
    function crashDelay(uint256 derivedNumber) external pure returns (uint256) {
        return _settlementDelay(_crashMultiplier(derivedNumber));
    }
}

/// @dev Drives the drand path of the crash market end to end against live evmnet rounds.
contract TerminationMarketTest is Test {
    uint256 private constant GENESIS = 1_727_521_075;
    uint256 private constant PERIOD = 3;
    uint256 private constant WINDOW = 7;

    /// @dev Live evmnet round 1000000, market zero's round.
    uint256 private constant ROUND = 1_000_000;
    bytes private constant ROUND_SIGNATURE =
        hex"139a803860ff6d842b822b8b37eaeccc4e278dd44440535a976530a1a503e85e11d84b824f18e608a85e627e6b1b08322060cbcf7eca1ea78489252907e8473a";

    /// @dev Live evmnet round 1000040, market one's round, two minutes after market zero's.
    uint256 private constant NEXT_ROUND = 1_000_040;
    bytes private constant NEXT_ROUND_SIGNATURE =
        hex"06a85e06b8b7d206a1d0a486d6811f70876797184c6c14c04ac0e1437e008a83203bf3e17d3c77de60c19048854172146cd6a57601f7a0860823bfdd96fb9695";

    /// @dev Live evmnet round 1000020, a valid signature for the wrong round.
    bytes private constant OTHER_ROUND_SIGNATURE =
        hex"0b42f73502620a30de56d84dcf348742485a74ee0a34e5c20968cafbe706ab3f1930a3443a7e1d67901717a1864227f349201ed85f56e1f0b762ebb7e176c389";

    bytes32 private constant OPEN_POSITION_TYPEHASH = keccak256("OpenPosition(uint256 marketIndex,bytes32 encryptedSalt)");
    bytes32 private constant CLOSE_POSITION_TYPEHASH =
        keccak256("ClosePosition(uint256 closePositionTimeMs,uint256 marketIndex,address user)");

    uint256 private constant AMOUNT = 1 ether;

    bytes private constant SALT = "market zero salt";
    bytes private constant NEXT_SALT = "market one salt";

    /// @dev keccak256(abi.encode(uint256(keccak256("raindecision.storage.TerminationMarket")) - 1)) & ~0xff
    bytes32 private constant MARKET_STORAGE = 0x786166be5d9cd656c4b703bb7e4a283989c13130abad3e830711881a0da06200;

    TerminationMarketHarness private market;
    CrashToken private token;
    CrashEntryPoint private entryPoint;

    address private alice = makeAddr("alice");
    address private bob = makeAddr("bob");
    address private signer;
    uint256 private signerKey;

    function setUp() public {
        (signer, signerKey) = makeAddrAndKey("signer");

        token = new CrashToken();
        entryPoint = new CrashEntryPoint();

        market = TerminationMarketHarness(
            address(
                new ERC1967Proxy(
                    address(new TerminationMarketHarness()),
                    abi.encodeCall(
                        TerminationMarket.initialize,
                        (address(this), signer, IERC20(address(token)), IEntryPoint(address(entryPoint)))
                    )
                )
            )
        );

        for (uint256 i; i < 2; i++) {
            address user = i == 0 ? alice : bob;
            token.mint(user, 100 ether);
            vm.prank(user);
            token.approve(address(market), type(uint256).max);
        }
    }

    /* ========================== OPEN ========================== */

    /// @dev The round is pinned past the open window plus two drand periods, so it cannot exist while bets are open.
    function test_firstOpen_pinsRoundAfterTheOpenWindow() public {
        uint256 t0 = _openTimeFor(ROUND);
        vm.warp(t0);

        vm.expectEmit(true, false, false, true, address(market));
        emit IDrandBeacon.TargetRandomnessRound(0, ROUND, _publishTime(ROUND));

        _openFirst(alice, 0, SALT);

        ITerminationMarket.Market memory m = market.marketTermination(0);
        assertEq(uint256(m.marketState), uint256(ITerminationMarket.MarketState.INITIALIZED), "initialized");
        assertEq(m.initializeTime, t0, "initialize time");
        assertEq(m.randomnessRound, ROUND, "pinned round");
        assertEq(m.encryptedSalt, keccak256(abi.encode(SALT)), "salt committed");
        assertGe(_publishTime(ROUND), t0 + WINDOW + 2 * PERIOD, "published after the window and the margin");
        assertEq(market.currentMarketIndexTermination(), 0, "still market zero");
    }

    /// @dev Opens inside the window join the current market without any randomness bookkeeping.
    function test_open_withinWindowJoinsTheCurrentMarket() public {
        _startMarketZero();

        vm.warp(block.timestamp + WINDOW);
        _join(bob);

        ITerminationMarket.Market memory m = market.marketTermination(0);
        assertEq(m.totalAssets, 2 * AMOUNT, "both positions counted");
        assertEq(market.currentMarketIndexTermination(), 0, "same market");
    }

    /// @dev Past the window an open has to settle the market first, which is impossible before it can crash.
    function test_open_afterWindowRevertsWhileTheMarketRuns() public {
        _startMarketZero();

        vm.warp(block.timestamp + WINDOW + 1);

        vm.expectRevert(ITerminationMarket.MarketInProgress.selector);
        _openAfter(bob, SALT, ROUND_SIGNATURE, NEXT_SALT);
    }

    /* ========================== CLOSE ========================== */

    /// @dev The curve starts at the pinned round's publish time, at exactly one times the stake.
    function test_close_atCurveStartPaysTheStake() public {
        _startMarketZero();

        _close(alice, _publishTime(ROUND) * 1000);

        assertEq(entryPoint.lastParticipant(), alice, "settled to alice");
        assertEq(entryPoint.lastSettlement(), AMOUNT, "one times the stake");
    }

    /// @dev Phase one of the curve adds one tenth of the stake per second.
    function test_close_followsTheCurve() public {
        _startMarketZero();

        _close(alice, _publishTime(ROUND) * 1000 + 5_000);

        assertEq(entryPoint.lastSettlement(), (AMOUNT * 15_000) / 10_000, "1.5x after five seconds");
    }

    /// @dev A close stamped before the curve starts wraps to a huge elapsed time and is rejected.
    function test_close_revertsBeforeTheCurveStarts() public {
        _startMarketZero();

        bytes memory signature = _closeSignature(alice, _publishTime(ROUND) * 1000 - 1);

        vm.prank(alice);
        vm.expectRevert(ITerminationMarket.ExceededMaxMarketDuration.selector);
        market.closePositionTermination(_publishTime(ROUND) * 1000 - 1, signature);
    }

    function test_close_revertsPastTheMaximumDuration() public {
        _startMarketZero();

        uint256 closeTimeMs = _publishTime(ROUND) * 1000 + 92_001;
        bytes memory signature = _closeSignature(alice, closeTimeMs);

        vm.prank(alice);
        vm.expectRevert(ITerminationMarket.ExceededMaxMarketDuration.selector);
        market.closePositionTermination(closeTimeMs, signature);
    }

    /* ========================== FINALIZE ========================== */

    /// @dev The next market's first open reveals the salt, verifies the round on chain and settles market zero.
    function test_nextOpen_finalizesThePreviousMarketWithTheVerifiedBeacon() public {
        _startMarketZero();

        bytes32 randomness = sha256(ROUND_SIGNATURE);
        uint256 derivedNumber = _derivedNumber(SALT, randomness);

        vm.warp(_openTimeFor(NEXT_ROUND));

        vm.expectEmit(false, false, false, true, address(market));
        emit ITerminationMarket.FinalizeMarketTermination(0, derivedNumber, SALT, randomness);

        _openAfter(bob, SALT, ROUND_SIGNATURE, NEXT_SALT);

        ITerminationMarket.Market memory settled = market.marketTermination(0);
        assertEq(uint256(settled.marketState), uint256(ITerminationMarket.MarketState.FINALIZED), "finalized");
        assertEq(settled.randomness, uint256(randomness), "beacon value recorded");
        assertEq(settled.derivedNumber, derivedNumber, "crash derived from salt and beacon");
        assertEq(settled.salt, SALT, "salt revealed");

        bytes memory marketZeroId = abi.encodeWithSelector(market.isMarketActive.selector, 0);
        assertEq(entryPoint.lastRestored(), marketZeroId, "restored");
        assertEq(entryPoint.lastDequeued(), marketZeroId, "dequeued");

        ITerminationMarket.Market memory next = market.marketTermination(1);
        assertEq(market.currentMarketIndexTermination(), 1, "moved on");
        assertEq(uint256(next.marketState), uint256(ITerminationMarket.MarketState.INITIALIZED), "next initialized");
        assertEq(next.randomnessRound, NEXT_ROUND, "next round pinned");
        assertEq(next.totalAssets, AMOUNT, "bob opened in the next market");
    }

    /// @dev Finalizing is held back until the crash has passed, and allowed straight after it.
    function test_nextOpen_revertsUntilTheCrashPasses() public {
        _startMarketZero();

        uint256 derivedNumber = _derivedNumber(SALT, sha256(ROUND_SIGNATURE));
        vm.warp(_publishTime(ROUND) + market.crashDelay(derivedNumber));

        vm.expectRevert(ITerminationMarket.MarketInProgress.selector);
        _openAfter(bob, SALT, ROUND_SIGNATURE, NEXT_SALT);

        vm.warp(block.timestamp + 1);
        _openAfter(bob, SALT, ROUND_SIGNATURE, NEXT_SALT);

        assertEq(market.currentMarketIndexTermination(), 1, "finalized one second later");
    }

    /// @dev A genuine drand signature for any round other than the pinned one is rejected.
    function test_nextOpen_revertsOnSignatureOfAnotherRound() public {
        _startMarketZero();
        vm.warp(_openTimeFor(NEXT_ROUND));

        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        _openAfter(bob, SALT, OTHER_ROUND_SIGNATURE, NEXT_SALT);
    }

    /// @dev The salt has to match the commitment made before the round existed.
    function test_nextOpen_revertsOnASaltThatBreaksTheCommitment() public {
        _startMarketZero();
        vm.warp(_openTimeFor(NEXT_ROUND));

        vm.expectRevert(ITerminationMarket.PreviousMarketValidationFailed.selector);
        _openAfter(bob, bytes("not the committed salt"), ROUND_SIGNATURE, NEXT_SALT);
    }

    /// @dev The owner can settle and roll the market over when nobody opens the next one.
    function test_forceInitialize_settlesAndStartsTheNextMarket() public {
        _startMarketZero();
        vm.warp(_openTimeFor(NEXT_ROUND));

        market.forceInitializeMarketTermination(SALT, ROUND_SIGNATURE, keccak256(abi.encode(NEXT_SALT)));

        assertEq(
            uint256(market.marketTermination(0).marketState),
            uint256(ITerminationMarket.MarketState.FINALIZED),
            "settled"
        );
        assertEq(market.marketTermination(1).randomnessRound, NEXT_ROUND, "next round pinned");
    }

    /// @dev Two markets back to back, each settled against its own verified round.
    function test_twoMarketsSettleAgainstTheirOwnRounds() public {
        _startMarketZero();

        vm.warp(_openTimeFor(NEXT_ROUND));
        _openAfter(bob, SALT, ROUND_SIGNATURE, NEXT_SALT);

        // Market one runs its course, then an owner roll-over settles it against its own round.
        uint256 nextDerived = _derivedNumber(NEXT_SALT, sha256(NEXT_ROUND_SIGNATURE));
        vm.warp(_publishTime(NEXT_ROUND) + market.crashDelay(nextDerived) + 1);

        market.forceInitializeMarketTermination(NEXT_SALT, NEXT_ROUND_SIGNATURE, keccak256(abi.encode(SALT)));

        ITerminationMarket.Market memory one = market.marketTermination(1);
        assertEq(uint256(one.marketState), uint256(ITerminationMarket.MarketState.FINALIZED), "market one settled");
        assertEq(one.randomness, uint256(sha256(NEXT_ROUND_SIGNATURE)), "its own round");
        assertEq(one.derivedNumber, nextDerived, "its own crash");
        assertEq(market.currentMarketIndexTermination(), 2, "market two current");
    }

    /* ========================== VOID ========================== */

    /// @dev A market nobody finalized can be voided ten minutes past its end, and the next one starts fresh.
    function test_void_afterTheDelayMovesOnAndRefundsAtStake() public {
        _startMarketZero();
        uint256 voidTime = _publishTime(ROUND) + 92 + 10 minutes;

        vm.warp(voidTime);
        vm.expectRevert(ITerminationMarket.MarketInProgress.selector);
        market.voidMarketTermination();

        vm.warp(voidTime + 1);
        vm.expectEmit(false, false, false, true, address(market));
        emit ITerminationMarket.VoidMarketTermination(0);
        market.voidMarketTermination();

        assertEq(uint256(market.marketTermination(0).marketState), uint256(ITerminationMarket.MarketState.VOIDED));
        assertEq(market.currentMarketIndexTermination(), 1, "moved on");
        assertEq(entryPoint.lastDequeued(), abi.encodeWithSelector(market.isMarketActive.selector, 0), "dequeued");

        vm.prank(alice);
        market.refundPositionTermination(0);
        assertEq(entryPoint.lastParticipant(), alice, "refunded to alice");
        assertEq(entryPoint.lastSettlement(), AMOUNT, "at the stake");

        vm.prank(alice);
        vm.expectRevert(ITerminationMarket.PositionAlreadyClosed.selector);
        market.refundPositionTermination(0);

        vm.prank(bob);
        vm.expectRevert(ITerminationMarket.PositionNonexistent.selector);
        market.refundPositionTermination(0);

        // The next open starts market one without needing market zero's salt.
        _openFirst(bob, 1, NEXT_SALT);
        assertEq(market.marketTermination(1).totalAssets, AMOUNT, "market one open");
    }

    function test_void_onlyOwner() public {
        _startMarketZero();
        vm.warp(_publishTime(ROUND) + 92 + 10 minutes + 1);

        vm.prank(alice);
        vm.expectRevert();
        market.voidMarketTermination();
    }

    function test_refund_revertsOnAMarketThatWasNotVoided() public {
        _startMarketZero();

        vm.prank(alice);
        vm.expectRevert(ITerminationMarket.MarketNotVoided.selector);
        market.refundPositionTermination(0);
    }

    /* ========================== LEGACY ========================== */

    /// @dev A market the VRF version left `STARTED` is settled with that version's derivation.
    function test_finalizeLegacy_settlesAStartedMarket() public {
        uint256 randomNumber = 123456789;
        bytes32 slot = keccak256(abi.encode(uint256(0), uint256(MARKET_STORAGE) + 6));
        vm.store(address(market), slot, bytes32(uint256(2))); // STARTED
        vm.store(address(market), bytes32(uint256(slot) + 5), bytes32(randomNumber));
        vm.store(address(market), bytes32(uint256(slot) + 7), keccak256(abi.encode(SALT)));

        vm.expectRevert(ITerminationMarket.PreviousMarketValidationFailed.selector);
        market.finalizeLegacyMarketTermination(0, NEXT_SALT);

        market.finalizeLegacyMarketTermination(0, SALT);

        ITerminationMarket.Market memory m = market.marketTermination(0);
        assertEq(uint256(m.marketState), uint256(ITerminationMarket.MarketState.FINALIZED), "finalized");
        assertEq(m.derivedNumber, (uint256(keccak256(abi.encode(randomNumber, SALT))) % 9890) + 110, "vrf derivation");
        assertEq(entryPoint.lastRestored(), abi.encodeWithSelector(market.isMarketActive.selector, 0), "restored");

        vm.expectRevert(ITerminationMarket.MarketNotInitialized.selector);
        market.finalizeLegacyMarketTermination(0, SALT);
    }

    /* ========================== HELPERS ========================== */

    /// @dev Unix time drand publishes `round` at.
    function _publishTime(uint256 round) private pure returns (uint256) {
        return GENESIS + (round - 1) * PERIOD;
    }

    /// @dev Latest first-open time at which the market pins `round`: its window then ends two periods before it.
    function _openTimeFor(uint256 round) private pure returns (uint256) {
        return GENESIS + (round - 3) * PERIOD - WINDOW;
    }

    /// @dev The crash the market derives, in hundredths of a multiplier.
    function _derivedNumber(bytes memory salt, bytes32 randomness) private pure returns (uint256) {
        return (uint256(keccak256(abi.encode(salt, randomness))) % 9890) + 110;
    }

    /// @dev Opens market zero with alice's position, pinned to `ROUND`.
    function _startMarketZero() private {
        vm.warp(_openTimeFor(ROUND));
        _openFirst(alice, 0, SALT);
    }

    function _openFirst(address user, uint256 marketIndex, bytes memory salt) private {
        bytes32 encryptedSalt = keccak256(abi.encode(salt));
        bytes memory signature = _sign(keccak256(abi.encode(OPEN_POSITION_TYPEHASH, marketIndex, encryptedSalt)));

        vm.prank(user);
        market.openPositionTermination(AMOUNT, "", "", encryptedSalt, signature);
    }

    function _join(address user) private {
        vm.prank(user);
        market.openPositionTermination(AMOUNT, "", "", bytes32(0), "");
    }

    /// @dev Opens the next market, settling the current one with `previousSalt` and `previousSignature`.
    function _openAfter(
        address user,
        bytes memory previousSalt,
        bytes memory previousSignature,
        bytes memory nextSalt
    ) private {
        // Market one: every caller settles market zero. Kept free of calls so `vm.expectRevert` sees the open.
        uint256 nextIndex = 1;
        bytes32 encryptedSalt = keccak256(abi.encode(nextSalt));
        bytes memory signature = _sign(keccak256(abi.encode(OPEN_POSITION_TYPEHASH, nextIndex, encryptedSalt)));

        vm.prank(user);
        market.openPositionTermination(AMOUNT, previousSalt, previousSignature, encryptedSalt, signature);
    }

    function _close(address user, uint256 closeTimeMs) private {
        bytes memory signature = _closeSignature(user, closeTimeMs);

        vm.prank(user);
        market.closePositionTermination(closeTimeMs, signature);
    }

    function _closeSignature(address user, uint256 closeTimeMs) private view returns (bytes memory) {
        return
            _sign(keccak256(abi.encode(CLOSE_POSITION_TYPEHASH, closeTimeMs, market.currentMarketIndexTermination(), user)));
    }

    function _sign(bytes32 structHash) private view returns (bytes memory) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("TerminationMarket"),
                keccak256("1"),
                block.chainid,
                address(market)
            )
        );

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash)));

        return abi.encodePacked(r, s, v);
    }
}
