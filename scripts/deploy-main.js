const hardhat = require("hardhat");

const { configure } = require("./helpers/config/config");
const { verifyContract, verifyProxy } = require("./helpers/libraries/auxiliary");
const { deployProxy } = require("./helpers/libraries/workflows");
const { CONFIG_STATE } = require("./helpers/shared/states");
const { LOG_TYPE } = require("./helpers/shared/types");
const { updateEnv } = require("./helpers/utils/env");
const { logNewline, logTag, wait } = require("./helpers/utils/tools");
const { fetchDomainSeparator } = require("./helpers/utils/var");

const deploy = async () => {
    // Configuring.
    const feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    await configure({ feeDataLogType: feeDataLogType });

    // Definition variables.
    const terminationMarketName = "TerminationMarket";
    const thresholdMarketName = "ThresholdMarket";
    const terminationMarketVersion = "1";
    const entryPointName = "EntryPoint";
    const randomNumberServiceName = "IRandomNumberService";

    // Deployment variables.
    let initialOwnerAddress = process.env.INITIAL_OWNER_ADDRESS;
    const signerAddress = process.env.SIGNER_ADDRESS;
    const defaultAssetAddress = process.env.DEFAULT_ASSET_ADDRESS;
    const entryPointAddress = process.env.ENTRY_POINT_ADDRESS;
    const randomNumberServiceAddress = process.env.RANDOM_NUMBER_SERVICE_ADDRESS;
    const minLine = process.env.MIN_LINE;
    const maxLine = process.env.MAX_LINE;

    // Setup variables.
    let maxExposureBps = process.env.MAX_EXPOSURE_BPS;
    let feeBps = process.env.FEE_BPS;

    // Conditional variables.
    if (CONFIG_STATE.environment === "hardhat" || CONFIG_STATE.environment === "localhost") {
        const [deployer] = await hre.ethers.getSigners();
        initialOwnerAddress = deployer.address;
    }

    // Structuring setup variables.
    maxExposureBps = maxExposureBps.split("|");
    feeBps = feeBps.split("|");
    feeBps = feeBps.map((value) => {
        return value.split("~");
    });

    // Constructor arguments.
    const terminationMarketConstructorArguments = [];
    const thresholdMarketConstructorArguments = [];

    // Initializer arguments.
    const terminationMarketInitializerArguments = [
        initialOwnerAddress,
        signerAddress,
        defaultAssetAddress,
        entryPointAddress,
        randomNumberServiceAddress
    ];
    const thresholdMarketInitializerArguments = [
        initialOwnerAddress,
        minLine,
        maxLine,
        defaultAssetAddress,
        entryPointAddress,
        randomNumberServiceAddress
    ];

    // Delimiting logs.
    logTag("Main");

    // Deploying.
    const terminationMarketProxy = await deployProxy(terminationMarketName, terminationMarketInitializerArguments);
    const thresholdMarketProxy = await deployProxy(thresholdMarketName, thresholdMarketInitializerArguments);

    // Separating logs.
    logNewline();

    // Delimiting logs.
    logTag("Variables");
    logTag("Domain separators");

    // Fetching domain separators.
    await fetchDomainSeparator(terminationMarketName, terminationMarketVersion, terminationMarketProxy.proxyAddress);

    // Separating logs.
    logNewline();

    // Setting up.
    const entryPointInstance = await hardhat.ethers.getContractAt(entryPointName, entryPointAddress);
    const randomNumberServiceInstance = await hardhat.ethers.getContractAt(
        randomNumberServiceName,
        randomNumberServiceAddress
    );

    const firstTerminationMarketSetup = await entryPointInstance.configureMarket(
        terminationMarketProxy.proxyAddress,
        maxExposureBps[0],
        feeBps[0]
    );
    await firstTerminationMarketSetup.wait();

    const secondTerminationMarketSetup = await randomNumberServiceInstance.setWhitelistedConsumer(
        terminationMarketProxy.proxyAddress,
        "true"
    );
    await secondTerminationMarketSetup.wait();

    const firstThresholdMarketSetup = await entryPointInstance.configureMarket(
        thresholdMarketProxy.proxyAddress,
        maxExposureBps[1],
        feeBps[1]
    );
    await firstThresholdMarketSetup.wait();

    const secondThresholdMarketSetup = await randomNumberServiceInstance.setWhitelistedConsumer(
        thresholdMarketProxy.proxyAddress,
        "true"
    );
    await secondThresholdMarketSetup.wait();

    console.log("Setup complete");

    // Updating env.
    updateEnv("TERMINATION_MARKET_ADDRESS", terminationMarketProxy.proxyAddress);
    updateEnv("THRESHOLD_MARKET_ADDRESS", thresholdMarketProxy.proxyAddress);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyContract(terminationMarketProxy.implementationAddress, terminationMarketConstructorArguments);
    await verifyContract(thresholdMarketProxy.implementationAddress, thresholdMarketConstructorArguments);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyProxy(terminationMarketProxy.proxyAddress);
    await verifyProxy(thresholdMarketProxy.proxyAddress);
};

deploy()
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
