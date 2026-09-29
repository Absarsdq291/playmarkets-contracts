// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test, stdError } from "forge-std/Test.sol";

import { DrandBeacon } from "../contracts/utils/DrandBeacon.sol";
import { IDrandBeacon } from "../contracts/interfaces/IDrandBeacon.sol";
import { DrandEvmnetVerifier } from "../contracts/libraries/DrandEvmnetVerifier.sol";

/// @dev Exposes the beacon's internals. Vectors are live drand evmnet rounds, as served by api.drand.sh.
contract DrandBeaconHarness is DrandBeacon {
    function roundAfter(uint256 timestamp) external pure returns (uint256) {
        return _roundAfter(timestamp);
    }

    function roundTime(uint256 randomnessRound) external pure returns (uint256) {
        return _roundTime(randomnessRound);
    }

    function verifyRandomness(uint256 randomnessRound, bytes memory signature) external view returns (bytes32) {
        return _verifyRandomness(randomnessRound, signature);
    }

    function verify(uint256 randomnessRound, bytes memory signature) external view returns (bool) {
        return DrandEvmnetVerifier.verify(randomnessRound, signature);
    }
}

contract DrandBeaconTest is Test {
    DrandBeaconHarness private beacon;

    /// @dev evmnet round 1.
    uint256 private constant ROUND_ONE = 1;
    bytes private constant ROUND_ONE_SIGNATURE =
        hex"11f812d738a36b2210dc88c2d635ad8039588205f42445d6de09e6530165c3462a23aca348c84badcf8df5321ac24577b7963d5b0d780bc4626baedb45cde373";
    bytes32 private constant ROUND_ONE_RANDOMNESS = 0x781b75698adc3af62cfa55db83cf0c73ae54e1ac8c0d4c3a2224126b65369ec5;

    /// @dev evmnet round 1000000.
    uint256 private constant ROUND_MILLION = 1_000_000;
    bytes private constant ROUND_MILLION_SIGNATURE =
        hex"139a803860ff6d842b822b8b37eaeccc4e278dd44440535a976530a1a503e85e11d84b824f18e608a85e627e6b1b08322060cbcf7eca1ea78489252907e8473a";
    bytes32 private constant ROUND_MILLION_RANDOMNESS =
        0x4da14d73e62d0c909d143e61a2adce866f6be3e7a9d58b1e32a95c87e780569c;

    function setUp() public {
        beacon = new DrandBeaconHarness();
    }

    /* ========================== VERIFICATION ========================== */

    function test_verify_acceptsBeaconSignature() public view {
        assertTrue(beacon.verify(ROUND_ONE, ROUND_ONE_SIGNATURE));
        assertTrue(beacon.verify(ROUND_MILLION, ROUND_MILLION_SIGNATURE));
    }

    function test_verify_rejectsSignatureOfAnotherRound() public view {
        assertFalse(beacon.verify(ROUND_ONE + 1, ROUND_ONE_SIGNATURE));
        assertFalse(beacon.verify(ROUND_MILLION, ROUND_ONE_SIGNATURE));
    }

    function test_verify_rejectsTamperedSignature() public view {
        bytes memory tampered = ROUND_ONE_SIGNATURE;
        tampered[63] = bytes1(uint8(tampered[63]) ^ 0x01);

        assertFalse(beacon.verify(ROUND_ONE, tampered));
    }

    function test_verify_rejectsWrongLength() public view {
        assertFalse(beacon.verify(ROUND_ONE, hex"00"));
    }

    function test_verifyRandomness_returnsPublishedValue() public view {
        assertEq(beacon.verifyRandomness(ROUND_ONE, ROUND_ONE_SIGNATURE), ROUND_ONE_RANDOMNESS);
        assertEq(beacon.verifyRandomness(ROUND_MILLION, ROUND_MILLION_SIGNATURE), ROUND_MILLION_RANDOMNESS);
    }

    function test_verifyRandomness_revertsOnForgery() public {
        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        beacon.verifyRandomness(ROUND_ONE + 1, ROUND_ONE_SIGNATURE);
    }

    function test_verifyRandomness_rejectsRoundZero() public {
        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        beacon.verifyRandomness(0, ROUND_ONE_SIGNATURE);
    }

    /* ========================== ROUND SCHEDULE ========================== */

    function test_roundTime_matchesBeaconSchedule() public view {
        assertEq(beacon.roundTime(1), beacon.DRAND_GENESIS_TIME());
        assertEq(beacon.roundTime(ROUND_MILLION), 1_730_521_072);
    }

    function test_roundTime_revertsOnUnsetRound() public {
        vm.expectRevert(stdError.arithmeticError);
        beacon.roundTime(0);
    }

    function test_roundAfter_pinsAtLeastTwoRoundsAhead() public view {
        uint256 genesis = beacon.DRAND_GENESIS_TIME();

        // Round 3 publishes at genesis + 6, exactly the margin from genesis.
        assertEq(beacon.roundAfter(genesis), 3);
        assertEq(beacon.roundAfter(genesis + 1), 4);
        assertEq(beacon.roundAfter(genesis + 3), 4);
        assertEq(beacon.roundAfter(genesis + 4), 5);
    }

    function testFuzz_roundAfter_keepsTheMargin(uint32 offset) public view {
        uint256 timestamp = beacon.DRAND_GENESIS_TIME() + offset;
        uint256 publishTime = beacon.roundTime(beacon.roundAfter(timestamp));
        uint256 margin = beacon.MARGIN_ROUNDS() * beacon.DRAND_PERIOD();

        // At least two rounds ahead, so a lagging sequencer timestamp cannot pin an already published round,
        // and no further than needed.
        assertGe(publishTime, timestamp + margin);
        assertLt(publishTime, timestamp + margin + beacon.DRAND_PERIOD());
    }
}
