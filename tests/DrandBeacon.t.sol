// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test, stdError } from "forge-std/Test.sol";

import { BLS } from "../contracts/libraries/BLS.sol";
import { DrandBeacon } from "../contracts/utils/DrandBeacon.sol";
import { IDrandBeacon } from "../contracts/interfaces/IDrandBeacon.sol";

/// @dev Exposes the beacon's internals. Vectors are live drand quicknet rounds, cross checked against the
/// noble curves library off chain and against the precompiles on Arbitrum One.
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

    function hashToG1(bytes memory message) external view returns (bytes memory) {
        return BLS.hashToG1(message, "BLS_SIG_BLS12381G1_XMD:SHA-256_SSWU_RO_NUL_");
    }

    function compressG1(bytes memory point) external pure returns (bytes memory) {
        return BLS.compressG1(point);
    }

    function verify(uint256 randomnessRound, bytes memory signature) external view returns (bool) {
        return
            BLS.verify(
                signature,
                abi.encodePacked(sha256(abi.encodePacked(uint64(randomnessRound)))),
                "BLS_SIG_BLS12381G1_XMD:SHA-256_SSWU_RO_NUL_",
                _publicKey()
            );
    }

    function _publicKey() private view returns (bytes memory) {
        return this.drandPublicKey();
    }
}

contract DrandBeaconTest is Test {
    DrandBeaconHarness private beacon;

    /// @dev quicknet round 1. Its y coordinate exceeds half the modulus, so the sign flag is set.
    uint256 private constant ROUND_ONE = 1;
    bytes private constant ROUND_ONE_SIGNATURE =
        hex"00000000000000000000000000000000155e7cb2d5c613ee0b2e28d6750aabbb78c39dcc96bd9d38c2c2e12198df95571de8e8e402a0cc48871c7089a2b3af4b000000000000000000000000000000000fbb74ee8788264320f2501b0fa0dd56363bcec5ce4b113b2bf1de6e331116c79191af99234824f03aeb10ab1c4c7771";
    bytes private constant ROUND_ONE_MESSAGE_POINT =
        hex"0000000000000000000000000000000015d3fa4eeea6c775ee329d2805948d00b920e5167e48d9ea5bfa41616ddec9d87b6ad2dd22805e4f2f68cb596ebe5c31000000000000000000000000000000000afbf46f98dc28479c595e3ceb8c8ee75827b16ea4e61528a5d1aae611f2733da88559db63b2fd2d46283b23f4cc3593";
    bytes private constant ROUND_ONE_COMPRESSED =
        hex"b55e7cb2d5c613ee0b2e28d6750aabbb78c39dcc96bd9d38c2c2e12198df95571de8e8e402a0cc48871c7089a2b3af4b";
    bytes32 private constant ROUND_ONE_RANDOMNESS = 0x1466a6cd24e327188770752f6134001c64d6efcc590ccc26b721611ad96f165a;

    /// @dev quicknet round 1000000. Its y coordinate is below half the modulus, so the sign flag is clear.
    uint256 private constant ROUND_MILLION = 1_000_000;
    bytes private constant ROUND_MILLION_SIGNATURE =
        hex"0000000000000000000000000000000003ad29e4c409f9470fc2ef02f90214df49e02b441a1a241a82d622d9f608ef98fd8b11a029f1bee9d9e83b45088abe720000000000000000000000000000000001776ff7408b39c5f6f9fa50746efd7eea17fbb61f2e7b9c849ff0528e5a3deeedd029d0df345199963d75ba93b5a02a";
    bytes private constant ROUND_MILLION_MESSAGE_POINT =
        hex"000000000000000000000000000000000533fbfd488393ea4e2fe335e2b768d112934e2477f335d4360c1ed8b96907740b49a16947fe30f7fc76433c70d0940b0000000000000000000000000000000005cf7470bbc5e814f87f58627718949c2ba851c3f1e29220da68829d3502953f3b557c97d72fc76caf341ea244730002";
    bytes private constant ROUND_MILLION_COMPRESSED =
        hex"83ad29e4c409f9470fc2ef02f90214df49e02b441a1a241a82d622d9f608ef98fd8b11a029f1bee9d9e83b45088abe72";
    bytes32 private constant ROUND_MILLION_RANDOMNESS =
        0xb22aad4794f7451896f7a371aa46106fd84d919f3f569acd5b2fddf1d1440af3;

    function setUp() public {
        beacon = new DrandBeaconHarness();
    }

    /* ========================== HASH TO CURVE ========================== */

    function test_hashToG1_matchesRfc9380() public view {
        assertEq(beacon.hashToG1(_message(ROUND_ONE)), ROUND_ONE_MESSAGE_POINT);
        assertEq(beacon.hashToG1(_message(ROUND_MILLION)), ROUND_MILLION_MESSAGE_POINT);
    }

    function test_hashToG1_separatesMessages() public view {
        assertTrue(keccak256(beacon.hashToG1(_message(1))) != keccak256(beacon.hashToG1(_message(2))));
    }

    /* ========================== COMPRESSION ========================== */

    function test_compressG1_matchesBeaconEncodingWithSignFlagSet() public view {
        assertEq(beacon.compressG1(ROUND_ONE_SIGNATURE), ROUND_ONE_COMPRESSED);
    }

    function test_compressG1_matchesBeaconEncodingWithSignFlagClear() public view {
        assertEq(beacon.compressG1(ROUND_MILLION_SIGNATURE), ROUND_MILLION_COMPRESSED);
    }

    function test_compressG1_rejectsMalformedPoint() public {
        vm.expectRevert(BLS.MalformedPoint.selector);
        beacon.compressG1(hex"1234");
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
        tampered[127] = bytes1(uint8(tampered[127]) ^ 0x01);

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

    /* ========================== ROUND SCHEDULE ========================== */

    function test_roundTime_matchesBeaconSchedule() public view {
        assertEq(beacon.roundTime(1), beacon.DRAND_GENESIS_TIME());
        assertEq(beacon.roundTime(ROUND_MILLION), 1_695_803_364);
        assertEq(beacon.roundTime(32_281_446), 1_789_647_702);
    }

    function test_roundTime_revertsOnUnsetRound() public {
        vm.expectRevert(stdError.arithmeticError);
        beacon.roundTime(0);
    }

    function testFuzz_roundAfter_isStrictlyLater(uint32 offset) public view {
        uint256 timestamp = beacon.DRAND_GENESIS_TIME() + offset;
        uint256 publishTime = beacon.roundTime(beacon.roundAfter(timestamp));

        // The targeted round lands after the given moment, and no more than one period after it, so a market
        // never waits longer than a single period for its curve to start.
        assertGt(publishTime, timestamp);
        assertLe(publishTime, timestamp + beacon.DRAND_PERIOD());
    }

    function _message(uint256 randomnessRound) private pure returns (bytes memory) {
        return abi.encodePacked(sha256(abi.encodePacked(uint64(randomnessRound))));
    }
}
