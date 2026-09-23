// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IDrandBeacon } from "../interfaces/IDrandBeacon.sol";
import { BLS } from "../libraries/BLS.sol";

/**
 * @title DrandBeacon
 * @author Playmarkets Team
 * @notice Fixes a future drand round for a game and verifies that round's value once the beacon publishes it,
 * supplying the half of the game randomness nobody involved in the game can choose.
 * @dev Stateless: the round and the value it resolves to are stored by the inheriting market, which sits
 * behind a UUPS proxy.
 *
 * The beacon is drand quicknet, run by the League of Entropy. Its rounds are threshold BLS signatures over the
 * round number alone, which makes them deterministic given the group key, so no participant can bias a round,
 * and unavailable before the round's scheduled time, so nobody can predict one. A round number is a pure
 * function of a timestamp, so a game can target a round whose value cannot exist until after its bets close.
 *
 * Verification runs against the EIP-2537 precompiles, enabled on Arbitrum One by ArbOS 51 on 8 January 2026.
 * Any caller can submit a round's signature: a forged one cannot verify, so the submitter is never trusted.
 */
abstract contract DrandBeacon is IDrandBeacon {
    /* ========================== STATE VARIABLES ========================== */

    /**
     * @inheritdoc IDrandBeacon
     * @dev drand quicknet.
     */
    bytes32 public constant DRAND_CHAIN_HASH = 0x52db9ba70e0cc0f6eaf7803dd07447a1f5477735fd3f661792ba94600c84e971;

    /**
     * @inheritdoc IDrandBeacon
     */
    uint256 public constant DRAND_GENESIS_TIME = 1_692_803_367;

    /**
     * @inheritdoc IDrandBeacon
     */
    uint256 public constant DRAND_PERIOD = 3;

    /// @dev Group public key of quicknet, an uncompressed G2 point in the EIP-2537 encoding.
    bytes private constant _DRAND_PUBLIC_KEY =
        hex"000000000000000000000000000000000d1fec758c921cc22b0e17e63aaf4bcb5ed66304de9cf809bd274ca73bab4af5a6e9c76a4bc09e76eae8991ef5ece45a0000000000000000000000000000000003cf0f2896adee7eb8b5f01fcad3912212c437e0073e911fb90022d3e760183c8c4b450b6a0a6c3ac6a5776a2d106451000000000000000000000000000000000e5db2b6bfbb01c867749cadffca88b36c24f3012ba09fc4d3022c5c37dce0f977d3adb5d183c7477c442b1f045152730000000000000000000000000000000001a714f2edb74119a2f2b0d5a7c75ba902d163700a61bc224ededd8e63aef7be1aaf8e93d7a9718b047ccddb3eb5d68b";

    /// @dev Domain separation tag of quicknet's `bls-unchained-g1-rfc9380` scheme.
    bytes private constant _DRAND_DOMAIN_SEPARATION_TAG = "BLS_SIG_BLS12381G1_XMD:SHA-256_SSWU_RO_NUL_";

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IDrandBeacon
     */
    function drandPublicKey() external pure returns (bytes memory) {
        return _DRAND_PUBLIC_KEY;
    }

    /**
     * @inheritdoc IDrandBeacon
     */
    function drandRoundTime(uint256 randomnessRound) external pure returns (uint256) {
        return _roundTime(randomnessRound);
    }

    /**
     * @dev First round the beacon publishes strictly after `timestamp`, whose value therefore cannot be known
     * at `timestamp`.
     * @param timestamp Time the round must follow.
     */
    function _roundAfter(uint256 timestamp) internal pure returns (uint256) {
        return ((timestamp - DRAND_GENESIS_TIME) / DRAND_PERIOD) + 2;
    }

    /**
     * @dev Unix time the beacon publishes `randomnessRound` at.
     *
     * Reverts for round zero rather than wrapping, so an unset round cannot pass for a timestamp.
     *
     * @param randomnessRound Beacon round to look up.
     */
    function _roundTime(uint256 randomnessRound) internal pure returns (uint256) {
        return DRAND_GENESIS_TIME + ((randomnessRound - 1) * DRAND_PERIOD);
    }

    /**
     * @dev Verifies `signature` is the beacon's for `randomnessRound` and returns that round's value.
     *
     * A valid signature is itself proof the round has been published, so no separate check that the round has
     * come around is needed. The value returned is the beacon's own published randomness for the round, the
     * SHA-256 of its compressed signature, so it can be compared byte for byte against any drand endpoint.
     *
     * @param randomnessRound Beacon round the signature is expected to be for.
     * @param signature Round signature, a G1 point in the EIP-2537 encoding.
     * @return randomness Value of that round.
     */
    function _verifyRandomness(uint256 randomnessRound, bytes memory signature) internal view returns (bytes32) {
        bytes memory message = abi.encodePacked(sha256(abi.encodePacked(uint64(randomnessRound))));

        if (!BLS.verify(signature, message, _DRAND_DOMAIN_SEPARATION_TAG, _DRAND_PUBLIC_KEY)) {
            revert InvalidRandomnessSignature();
        }

        return sha256(BLS.compressG1(signature));
    }

    /**
     * @dev Mixes the two randomness inputs into the value the game is dealt from.
     * @param serverSeed Server seed, committed as `keccak256(serverSeed)` before the round is known.
     * @param randomness Value of the game's beacon round.
     */
    function _combineRandomness(bytes memory serverSeed, bytes32 randomness) internal pure returns (bytes32) {
        return keccak256(abi.encode(serverSeed, randomness));
    }
}
