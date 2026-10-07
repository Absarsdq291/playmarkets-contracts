const { CONFIG_STATE, WORKFLOW_STATE } = require("../shared/states");
const { LOG_TYPE } = require("../shared/types");
const { getFeeData } = require("../utils/fee");

const { deployContractAction, deployProxyAction, upgradeProxyAction } = require("./actions");
const { estimateContractDeploymentGas } = require("./auxiliary");

const deployContract = async (contractName, constructorArguments) => {
    // Getting gas limit.
    const gasLimit = await estimateContractDeploymentGas(contractName, constructorArguments);

    // Getting fee data.
    const feeDataLogType = LOG_TYPE.QUIET;
    const feeData = await getFeeData({ feeDataLogType: feeDataLogType });

    // Calling deploy contract action.
    const contractAddress = await deployContractAction(contractName, constructorArguments, {
        type: CONFIG_STATE.txType,
        gasLimit: gasLimit,
        ...feeData
    });

    return contractAddress;
};

const deployDiamond = async () => {};

const deployProxy = async (contractName, initializerArguments, constructorArguments, externalLibraries = {}) => {
    // Getting fee data.
    const feeDataLogType = LOG_TYPE.QUIET;
    const feeData = await getFeeData({ feeDataLogType: feeDataLogType });

    // Calling deploy proxy action.
    const proxy = await deployProxyAction(
        contractName,
        initializerArguments,
        {
            kind: WORKFLOW_STATE.kind,
            type: CONFIG_STATE.txType,
            ...feeData,
            constructorArgs: constructorArguments,
            redeployImplementation: "always",
            initializer: WORKFLOW_STATE.initializer
        },
        {
            libraries: externalLibraries
        }
    );

    return proxy;
};

const upgradeDiamond = async () => {};

const upgradeProxy = async (
    contractName,
    proxyAddress,
    constructorArguments,
    reinitializer = "",
    reinitializerArguments = [],
    externalLibraries = {}
) => {
    // Getting fee data.
    const feeDataLogType = LOG_TYPE.QUIET;
    const feeData = await getFeeData({ feeDataLogType: feeDataLogType });

    // Calling upgrade proxy action.
    const proxy = await upgradeProxyAction(
        contractName,
        proxyAddress,
        {
            // call: { fn: reinitializer, args: reinitializerArguments },
            type: CONFIG_STATE.txType,
            ...feeData,
            constructorArgs: constructorArguments,
            redeployImplementation: "always",
            // The drand verifier is stateless, so linking it is safe.
            unsafeAllow: Object.keys(externalLibraries).length > 0 ? ["external-library-linking"] : [],
            // The drand markets rename the VRF fields they reuse, annotated with `oz-renamed-from`, which OZ does
            // not read on struct members.
            unsafeAllowRenames: Object.keys(externalLibraries).length > 0
        },
        {
            libraries: externalLibraries
        }
    );

    return proxy;
};

const upgradeProxy2 = async (
    contractName,
    proxyAddress,
    constructorArguments,
    reinitializer = "",
    reinitializerArguments = [],
    externalLibraries = {}
) => {
    // Getting fee data.
    const feeDataLogType = LOG_TYPE.QUIET;
    const feeData = await getFeeData({ feeDataLogType: feeDataLogType });

    // Calling upgrade proxy action.
    const proxy = await upgradeProxyAction(contractName, proxyAddress, {
        unsafeSkipStorageCheck: true,
        call: { fn: reinitializer, args: reinitializerArguments },
        type: CONFIG_STATE.txType,
        ...feeData,
        constructorArgs: constructorArguments,
        redeployImplementation: "always"
    });

    return proxy;
};

module.exports = {
    deployContract,
    deployDiamond,
    deployProxy,
    upgradeDiamond,
    upgradeProxy,
    upgradeProxy2
};
