const CONFIG_STATE = {
    blockTime: undefined,
    chainId: undefined,
    environment: undefined,
    feeData: undefined,
    gasPrice: undefined,
    gasPriceIncrementFactor: undefined,
    txType: undefined
};

const ENV_STATE = {};

const WORKFLOW_STATE = {
    initializer: "initialize",
    kind: "uups"
};

module.exports = {
    CONFIG_STATE,
    ENV_STATE,
    WORKFLOW_STATE
};
