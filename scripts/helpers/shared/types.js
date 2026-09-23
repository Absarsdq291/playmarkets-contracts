const FACET_CUT_ACTION = Object.freeze({
    /**
     * Add new function selectors to the diamond.
     * @type {number}
     * @description Adds new function selectors that don't already exist in the diamond.
     * The facet address must be non-zero and the selectors must not exist in the diamond.
     * @example getFacetCuts(facetNames, FacetCutAction.Add, facetAddresses)
     */
    Add: 0,

    /**
     * Replace existing function selectors in the diamond.
     * @type {number}
     * @description Replaces existing function selectors with implementations from a new facet.
     * The facet address must be non-zero and different from the existing facet address.
     * @example getFacetCuts(facetNames, FacetCutAction.Replace, facetAddresses)
     */
    Replace: 1,

    /**
     * Remove function selectors from the diamond.
     * @type {number}
     * @description Removes function selectors from the diamond.
     * The facet address must be zero address and the selectors must exist in the diamond.
     * @example getFacetCuts(facetNames, FacetCutAction.Remove, [hardhat.ethers.ZeroAddress])
     */
    Remove: 2
});

const LOG_TYPE = Object.freeze({
    /**
     * All logging disabled.
     * @type {string}
     * @description Suppresses all log output from both primary function logic and secondary function calls.
     * @example fun(data, LOG_TYPE.QUIET)
     */
    QUIET: "0",

    /**
     * Primary logging disabled, secondary logging enabled.
     * @type {string}
     * @description Suppresses log output from primary function logic while preserving secondary function logs.
     * @example fun(data, LOG_TYPE.PRIMARY_QUIET)
     */
    PRIMARY_QUIET: "1",

    /**
     * Secondary logging disabled, primary logging enabled.
     * @type {string}
     * @description Suppresses log output from secondary function calls while preserving primary function logs.
     * @example fun(data, LOG_TYPE.SECONDARY_QUIET)
     */
    SECONDARY_QUIET: "2",

    /**
     * All logging enabled.
     * @type {string}
     * @description Enables verbose log output from both primary function logic and secondary function calls.
     * @example fun(data, LOG_TYPE.VERBOSE)
     */
    VERBOSE: "3"
});

const TX_TYPE = Object.freeze({
    /**
     * Legacy transaction type (pre-EIP-1559).
     * @type {string}
     * @description Type 0 transactions use the traditional gasPrice mechanism.
     * @see {@link https://ethereum.org/en/developers/docs/transactions/|Ethereum Transaction Documentation}
     */
    TYPE0: "0",

    /**
     * EIP-1559 transaction type.
     * @type {string}
     * @description Type 2 transactions support dynamic fee structure with maxFeePerGas and maxPriorityFeePerGas.
     * @see {@link https://eips.ethereum.org/EIPS/eip-1559|EIP-1559 Specification}
     */
    TYPE2: "2"
});

module.exports = {
    FACET_CUT_ACTION,
    LOG_TYPE,
    TX_TYPE
};
