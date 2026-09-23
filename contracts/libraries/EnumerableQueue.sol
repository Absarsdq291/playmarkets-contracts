// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/**
 * @title EnumerableQueue
 * @author Playmarkets Team
 * @notice Provides an enumerable queue data structure with O(1) add, remove, and membership checks.
 * @dev Implements a swap-and-pop queue pattern backed by a dynamic array and an index mapping. Items are identified
 * by a keccak256 hash of their encoded data. Duplicate additions are silently ignored and removals of non-existent
 * items return early without reverting.
 */
library EnumerableQueue {
    /* ========================== TYPES ========================== */

    /// @dev Represents the queue items.
    struct Item {
        /// @custom:member market Address of the market used to perform entry.
        address market;
        /// @custom:member marketId Unique market identifier. Also used as calldata for querying market activity state.
        bytes marketId;
    }

    /// @dev Represents the queue.
    struct Queue {
        /// @custom:member items Array of queue items.
        Item[] items;
        /// @custom:member indexOf Mapping from queue identifier to index plus one. Zero value means not in queue.
        mapping(bytes32 queueId => uint256 indexPlusOne) indexOf;
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @dev Adds a market to the active queue.
     *
     * See {_add}.
     *
     * @param queue Storage reference to the queue.
     * @param market Address of the market contract.
     * @param marketId Encoded market identifier.
     */
    function add(Queue storage queue, address market, bytes memory marketId) internal {
        Item memory item = Item({ market: market, marketId: marketId });

        _add(queue, item);
    }

    /**
     * @dev Removes a market from the active queue.
     *
     * See {_remove}.
     *
     * @param queue Storage reference to the queue.
     * @param market Address of the market contract.
     * @param marketId Encoded market identifier.
     */
    function remove(Queue storage queue, address market, bytes memory marketId) internal {
        Item memory item = Item({ market: market, marketId: marketId });

        _remove(queue, item);
    }

    /**
     * @dev Removes item at the given index using swap-and-pop pattern.
     * @param queue Storage reference to the queue.
     * @param indexToRemove The index to remove.
     * @param queueId The queue identifier being removed.
     */
    function removeAtIndex(Queue storage queue, uint256 indexToRemove, bytes32 queueId) internal {
        uint256 lastIndex;

        unchecked {
            lastIndex = queue.items.length - 1;
        }

        if (indexToRemove != lastIndex) {
            Item memory lastQueueData = queue.items[lastIndex];
            bytes32 lastQueueId = generateQueueId(lastQueueData);

            queue.items[indexToRemove] = lastQueueData;

            unchecked {
                queue.indexOf[lastQueueId] = indexToRemove + 1;
            }
        }

        queue.items.pop();

        delete queue.indexOf[queueId];
    }

    /**
     * @dev Generates a unique queue identifier from item queue data.
     * @param item Item queue data.
     * @return queueId Generated unique queue identifier.
     */
    function generateQueueId(Item memory item) internal pure returns (bytes32) {
        return keccak256(abi.encode(item));
    }

    /**
     * @dev Adds queue data to the active queue.
     * @param queue Storage reference to the queue.
     * @param item Item queue data to add.
     */
    function _add(Queue storage queue, Item memory item) private {
        bytes32 queueId = generateQueueId(item);

        if (queue.indexOf[queueId] != 0) {
            return;
        }

        queue.items.push(item);
        queue.indexOf[queueId] = queue.items.length;
    }

    /**
     * @dev Removes queue data from the active queue.
     *
     * See {removeAtIndex}.
     *
     * NOTE: Returns early if the item is not present.
     *
     * @param queue Storage reference to the queue.
     * @param item Item queue data to remove.
     */
    function _remove(Queue storage queue, Item memory item) private {
        bytes32 queueId = generateQueueId(item);
        uint256 indexPlusOne = queue.indexOf[queueId];

        if (indexPlusOne == 0) {
            return;
        }

        uint256 indexToRemove;

        unchecked {
            indexToRemove = indexPlusOne - 1;
        }

        removeAtIndex(queue, indexToRemove, queueId);
    }
}
