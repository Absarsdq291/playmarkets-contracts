// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

/**
 * @title IDrandBeacon
 * @author Playmarkets Team
 * @notice Interface for the drand half of the game randomness.
 */
interface IDrandBeacon {
    /* ========================== EVENTS ========================== */

    /**
     * @notice Emitted when the beacon round supplying a game's randomness is fixed.
     * @param gameIndex Index of the game.
     * @param randomnessRound Beacon round whose value the game will be derived from.
     * @param publishTime Unix time the beacon publishes that round at.
     */
    event TargetRandomnessRound(uint256 indexed gameIndex, uint256 randomnessRound, uint256 publishTime);

    /**
     * @notice Emitted when `finalizeGame` verifies the round the game's last cards are dealt from.
     * @param gameIndex Index of the game.
     * @param randomnessRound Beacon round that was verified.
     * @param randomness Value of that beacon round.
     */
    event FinalRandomnessRound(uint256 indexed gameIndex, uint256 randomnessRound, bytes32 randomness);

    /**
     * @notice Emitted when a game is voided because its pinned beacon round never arrived.
     * @param gameIndex Index of the voided game.
     * @param randomnessRound Beacon round the game was waiting on.
     */
    event VoidGame(uint256 indexed gameIndex, uint256 randomnessRound);

    /* ========================== ERRORS ========================== */

    /// @dev Thrown when a submitted signature is not the beacon's for the round it is verified against.
    error InvalidRandomnessSignature();

    /// @dev Thrown when unpausing while a round is pinned.
    error RandomnessRoundPinned();

    /// @dev Thrown when voiding a game whose pinned round is not `BEACON_TIMEOUT` overdue.
    error BeaconNotTimedOut();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Chain hash identifying the beacon this contract trusts.
     */
    function DRAND_CHAIN_HASH() external view returns (bytes32);

    /**
     * @notice Unix time the beacon's first round was published at.
     */
    function DRAND_GENESIS_TIME() external view returns (uint256);

    /**
     * @notice Seconds between beacon rounds.
     */
    function DRAND_PERIOD() external view returns (uint256);

    /**
     * @notice Group public key of the beacon, a 128 byte G2 point.
     */
    function drandPublicKey() external view returns (bytes memory);

    /**
     * @notice Unix time the beacon publishes `randomnessRound` at.
     * @param randomnessRound Beacon round to look up.
     * @return publishTime Time that round is published at.
     */
    function drandRoundTime(uint256 randomnessRound) external view returns (uint256);
}
