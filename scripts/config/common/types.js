const LOG_TYPE = Object.freeze({
    // All logging disabled.
    QUIET: "0",

    // Primary logging disabled, secondary logging enabled.
    PRIMARY_QUIET: "1",

    // Secondary logging disabled, primary logging enabled.
    SECONDARY_QUIET: "2",

    // All logging enabled.
    VERBOSE: "3"
});

const TX_TYPE = Object.freeze({
    // Legacy transaction type (pre-EIP-1559).
    TYPE0: "0",

    // EIP-1559 transaction type.
    TYPE2: "2"
});

module.exports = {
    LOG_TYPE,
    TX_TYPE
};
