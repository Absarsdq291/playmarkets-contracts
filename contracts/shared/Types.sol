// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/// @dev Represents the final outcome of a closed position where applicable.
enum PositionState {
    LOSS,
    PROFIT,
    PAYOFF
}
