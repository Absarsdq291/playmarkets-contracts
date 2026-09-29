// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IDrandBeacon } from "../interfaces/IDrandBeacon.sol";
import { DrandEvmnetVerifier } from "../libraries/DrandEvmnetVerifier.sol";

/**
 * @title DrandBeacon
 * @author Playmarkets Team
 * @notice Fixes a future drand round for a game and verifies that round's value once the beacon publishes it,
 * supplying the half of the game randomness nobody involved in the game can choose.
 * @dev Stateless: the round and the value it resolves to are stored by the inheriting market, which sits
 * behind a UUPS proxy.
 *
 * The beacon is drand evmnet. Signatures are checked by the linked {DrandEvmnetVerifier}; a forged one cannot
 * verify, so the submitter is never trusted.
 */
abstract contract DrandBeacon is IDrandBeacon {
    /* ========================== STATE VARIABLES ========================== */

    /**
     * @inheritdoc IDrandBeacon
     * @dev drand evmnet.
     */
    bytes32 public constant DRAND_CHAIN_HASH = 0x04f1e9062b8a81f848fded9c12306733282b2727ecced50032187751166ec8c3;

    /**
     * @inheritdoc IDrandBeacon
     */
    uint256 public constant DRAND_GENESIS_TIME = 1_727_521_075;

    /**
     * @inheritdoc IDrandBeacon
     */
    uint256 public constant DRAND_PERIOD = 3;

    /// @notice Rounds a pinned round lands after the pin at least, covering sequencer timestamp lag.
    uint256 public constant MARGIN_ROUNDS = 2;

    /// @notice Seconds after a pinned round's publish time from which a game still waiting on it can be voided.
    uint256 public constant BEACON_TIMEOUT = 1 hours;

    /* ========================== FUNCTIONS ========================== */

    /**
     * @inheritdoc IDrandBeacon
     */
    function drandPublicKey() external pure returns (bytes memory) {
        return DrandEvmnetVerifier.PUBLIC_KEY;
    }

    /**
     * @inheritdoc IDrandBeacon
     */
    function drandRoundTime(uint256 randomnessRound) external pure returns (uint256) {
        return _roundTime(randomnessRound);
    }

    /**
     * @dev First round the beacon publishes at least `MARGIN_ROUNDS` periods after `timestamp`, 6 to 8 seconds.
     * @param timestamp Time the round must follow.
     */
    function _roundAfter(uint256 timestamp) internal pure returns (uint256) {
        return
            (timestamp + MARGIN_ROUNDS * DRAND_PERIOD - DRAND_GENESIS_TIME + DRAND_PERIOD - 1) / DRAND_PERIOD + 1;
    }

    /**
     * @dev Whether `randomnessRound` is `BEACON_TIMEOUT` past its publish time.
     * @param randomnessRound Pinned beacon round.
     */
    function _beaconTimedOut(uint256 randomnessRound) internal view returns (bool) {
        return block.timestamp > _roundTime(randomnessRound) + BEACON_TIMEOUT;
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
     * SHA-256 of its signature, so it can be compared byte for byte against any drand endpoint.
     *
     * @param randomnessRound Beacon round the signature is expected to be for.
     * @param signature Round signature, a 64 byte G1 point.
     * @return randomness Value of that round.
     */
    function _verifyRandomness(uint256 randomnessRound, bytes memory signature) internal view returns (bytes32) {
        // Round zero means nothing is pinned.
        if (randomnessRound == 0 || !DrandEvmnetVerifier.verify(randomnessRound, signature)) {
            revert InvalidRandomnessSignature();
        }

        return sha256(signature);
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
