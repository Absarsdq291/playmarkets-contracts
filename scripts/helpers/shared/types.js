const FACET_CUT_ACTION = Object.freeze({
    // Add new function selectors to the diamond.
    Add: 0,

    // Replace existing function selectors in the diamond.
    Replace: 1,

    // Remove function selectors from the diamond.
    Remove: 2
});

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
    FACET_CUT_ACTION,
    LOG_TYPE,
    TX_TYPE
};
