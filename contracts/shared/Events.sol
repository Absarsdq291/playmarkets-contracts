// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/**
 * @dev Emitted when the address of the conduit contract is changed.
 * @param newConduit Address of the new conduit contract.
 * @param oldConduit Address of the previous conduit contract.
 */
event UpdateConduit(address newConduit, address oldConduit);

/**
 * @dev Emitted when the address of the entry point contract is changed.
 * @param newEntryPoint Address of the new entry point contract.
 * @param oldEntryPoint Address of the previous entry point contract.
 */
event UpdateEntryPoint(address newEntryPoint, address oldEntryPoint);

/**
 * @dev Emitted when the address of the default asset token is changed.
 * @param newDefaultAsset Address of the new default asset token.
 * @param oldDefaultAsset Address of the previous default asset token.
 */
event UpdateDefaultAsset(address newDefaultAsset, address oldDefaultAsset);

/**
 * @dev Emitted when the address of the random number service contract is changed.
 * @param newRandomNumberService Address of the new random number service contract.
 * @param oldRandomNumberService Address of the previous random number service contract.
 */
event UpdateRandomNumberService(address newRandomNumberService, address oldRandomNumberService);
