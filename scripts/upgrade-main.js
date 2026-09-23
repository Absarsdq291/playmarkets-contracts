const { configure } = require("./helpers/config/config");
const { verifyContract, verifyProxy } = require("./helpers/libraries/auxiliary");
const { upgradeProxy } = require("./helpers/libraries/workflows");
const { CONFIG_STATE } = require("./helpers/shared/states");
const { LOG_TYPE } = require("./helpers/shared/types");
const { wait } = require("./helpers/utils/tools");

const upgrade = async () => {
    // Configuring.
    const feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    await configure({ feeDataLogType: feeDataLogType });

    // Definition variables.
    const terminationMarketName = "TerminationMarket";
    const thresholdMarketName = "ThresholdMarket";

    // Conditional variables.
    if (CONFIG_STATE.environment === "hardhat" || CONFIG_STATE.environment === "localhost") {
        const [deployer] = await hre.ethers.getSigners();
        initialOwnerAddress = deployer.address;
    }

    // Upgrade variables.
    const terminationMarketProxyAddress = process.env.TERMINATION_MARKET_ADDRESS;
    const thresholdMarketProxyAddress = process.env.THRESHOLD_MARKET_ADDRESS;

    // Constructor arguments.
    const terminationMarketConstructorArguments = [];
    const thresholdMarketConstructorArguments = [];

    // Upgrading.
    const newTerminationMarketImplementationAddress = await upgradeProxy(
        terminationMarketName,
        terminationMarketProxyAddress,
        terminationMarketConstructorArguments
    );
    const newThresholdMarketImplementationAddress = await upgradeProxy(
        thresholdMarketName,
        thresholdMarketProxyAddress,
        thresholdMarketConstructorArguments
    );

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyContract(newTerminationMarketImplementationAddress, terminationMarketConstructorArguments);
    await verifyContract(newThresholdMarketImplementationAddress, thresholdMarketConstructorArguments);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyProxy(terminationMarketProxyAddress);
    await verifyProxy(thresholdMarketProxyAddress);
};

upgrade()
    .catch((error) => {
        // Logging error.
        console.error(error);

        // Setting failure exit code.
        process.exitCode = 1;
    })
    .finally(() => {
        // Exiting.
        process.exit();
    });
