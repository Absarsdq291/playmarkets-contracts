// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { TerminationMarket } from "../contracts/TerminationMarket.sol";

/// @dev Exposes the inverse of the settlement curve, which decides when a market may be finalized.
contract SettlementCurveHarness is TerminationMarket {
    function settlementDelay(uint256 derivedNumber) external pure returns (uint256) {
        return _settlementDelay(derivedNumber);
    }
}

contract SettlementCurveTest is Test {
    /// @dev Grace period the delay adds on top of the crash, in seconds.
    uint256 private constant GRACE = 10;

    /// @dev Maximum market duration in seconds, which the delay is capped at.
    uint256 private constant MAX_DELAY = 92;

    uint256 private constant MIN_DERIVED_NUMBER = 110;
    uint256 private constant MAX_DERIVED_NUMBER = 9999;

    SettlementCurveHarness private curve;

    function setUp() public {
        curve = new SettlementCurveHarness();
    }

    /// @dev Crash times computed off chain from the curve in {_calculateSettlement}, rounded up and graced.
    function test_settlementDelay_matchesCurveInverse() public view {
        assertEq(curve.settlementDelay(110), 1 + GRACE); // 1.10x, the earliest possible crash
        assertEq(curve.settlementDelay(200), 10 + GRACE); // 2.00x, end of phase one
        assertEq(curve.settlementDelay(201), 11 + GRACE); // 2.01x, start of phase two
        assertEq(curve.settlementDelay(400), 20 + GRACE); // 4.00x, end of phase two
        assertEq(curve.settlementDelay(401), 21 + GRACE); // 4.01x, start of phase three
        assertEq(curve.settlementDelay(1000), 32 + GRACE); // 10.00x
        assertEq(curve.settlementDelay(3184), 52 + GRACE); // 31.84x
        assertEq(curve.settlementDelay(5054), 65 + GRACE); // 50.54x, roughly the median round
    }

    function test_settlementDelay_capsAtMaxMarketDuration() public view {
        assertEq(curve.settlementDelay(9931), MAX_DELAY); // 99.31x, where the crash reaches the cap
        assertEq(curve.settlementDelay(MAX_DERIVED_NUMBER), MAX_DELAY);
    }

    function testFuzz_settlementDelay_staysWithinTheRound(uint256 derivedNumber) public view {
        derivedNumber = bound(derivedNumber, MIN_DERIVED_NUMBER, MAX_DERIVED_NUMBER);

        uint256 delay = curve.settlementDelay(derivedNumber);

        // Never ends a market before its earliest possible crash, and never holds one past the point its
        // positions stop being closeable.
        assertGe(delay, 1 + GRACE);
        assertLe(delay, MAX_DELAY);
    }

    function testFuzz_settlementDelay_neverShrinksWithTheMultiplier(uint256 derivedNumber) public view {
        derivedNumber = bound(derivedNumber, MIN_DERIVED_NUMBER, MAX_DERIVED_NUMBER - 1);

        // A larger multiplier is always reached later, so a market can never be ended earlier by drawing one.
        assertGe(curve.settlementDelay(derivedNumber + 1), curve.settlementDelay(derivedNumber));
    }
}
