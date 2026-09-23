/**
 * @dev Mirrors `IBlackjackMarket.GameOutcome`, which is emitted as its underlying `uint8`. Kept as a helper so the
 * enum is decoded in one place and the schema can expose a readable string instead of an index.
 */
export function gameOutcome(value: i32): string {
    if (value == 0) {
        return "PLAYER";
    } else if (value == 1) {
        return "DEALER";
    } else if (value == 2) {
        return "PUSH";
    }

    return "UNKNOWN";
}
