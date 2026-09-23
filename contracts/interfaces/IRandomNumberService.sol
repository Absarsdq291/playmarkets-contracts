// SPDX-License-Identifier: MIT

pragma solidity ^0.8.0;

/**
 * @title IRandomNumberService
 * @author Playmarkets Team
 * @notice Interface for the random number service contract.
 */
interface IRandomNumberService {
    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Requests random words from the Chainlink VRF coordinator.
     * @dev This method interacts with the Chainlink VRF to obtain verifiable randomness.
     * @param user Address of the user initiating the request.
     * @param callbackSelector Selector of the function to use for callback.
     * @param requestConfirmations Number of blocks to wait after a request is submitted.
     * @return requestId Id associated with the vrf request.
     */
    function requestVRF(address user, bytes4 callbackSelector, uint16 requestConfirmations) external returns (uint256);

    /**
     * @notice Whitelists or remove from whitelist an external consumer contract to allow it to receive random numbers.
     * @dev Only the contract owner can call this function. Reverts if the provided address is zero.
     * @param consumer The address of the consumer contract to whitelist.
     * @param status Boolean value to Whitelists or remove from whitelist.
     */
    function setWhitelistedConsumer(address consumer, bool status) external;
}
