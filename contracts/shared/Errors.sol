// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/**
 * @dev Thrown when signature recovery is incorrect or invalid.
 */
error IncorrectSignatureRecovery();

/**
 * @dev Thrown when an address is invalid. For example, `address(0)`.
 */
error InvalidAddress();

/**
 * @dev Thrown when an amount is invalid. For example, `0`.
 */
error InvalidAmount();

/**
 * @dev Thrown when an assignment is invalid. For example, `newVariable == stateVariable`.
 */
error InvalidAssignment();

/**
 * @dev Thrown when a bytes array is invalid. For example, `bytes.length() == 0`.
 */
error InvalidBytesArray();
