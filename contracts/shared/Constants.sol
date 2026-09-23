// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

// keccak256("Authority")
/// @dev Authority role.
bytes32 constant _AUTHORITY_ROLE = 0x8b16b0b80f67879a61157c5541d94886825d45098bee58e37e2d2e87b2fe367b;

// keccak256("Caller")
/// @dev Caller role.
bytes32 constant _CALLER_ROLE = 0x19efed7511dad497f336fbaa05740ad432d42bb8e64228479f57ef6936bb2a9c;

// keccak256("Manager")
/// @dev Manager role.
bytes32 constant _MANAGER_ROLE = 0x6d439300980e333f0256d64be2c9f67e86f4493ce25f82498d6db7f4be3d9e6f;

// keccak256("Operator")
/// @dev Operator role.
bytes32 constant _OPERATOR_ROLE = 0x97667070c54ef182b0f5858b034beac1b6f3089aa2d3188bb1e8929f4fa9b929;

// keccak256("Owner")
/// @dev Owner role.
bytes32 constant _OWNER_ROLE = 0x929f3fd6848015f83b9210c89f7744e3941acae1195c8bf9f5798c090dc8f497;

/// @dev Default number of iterations in a market.
uint256 constant _DEFAULT_ITERATIONS = 1;
