const hardhat = require("hardhat");

const { configure } = require("./helpers/config/config");
const { verifyContract, verifyProxy } = require("./helpers/libraries/auxiliary");
const { deployProxy } = require("./helpers/libraries/workflows");
const { AUTHORITY_ROLE, ROUTE_TYPE } = require("./helpers/shared/constants");
const { CONFIG_STATE } = require("./helpers/shared/states");
const { LOG_TYPE } = require("./helpers/shared/types");
const { updateEnv } = require("./helpers/utils/env");
const { logTag, wait } = require("./helpers/utils/tools");

const deploy = async () => {
    // Configuring.
    const feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    await configure({ feeDataLogType: feeDataLogType });

    // Definition variables.
    const conduitName = "Conduit";
    const reservoirName = "Reservoir";
    const entryPointName = "EntryPoint";

    // Deployment variables.
    let initialOwnerAddress = process.env.INITIAL_OWNER_ADDRESS;
    const managerAddress = process.env.MANAGER_ADDRESS;
    const slippageBps = process.env.SLIPPAGE_BPS;
    const backupAddress = process.env.BACKUP_ADDRESS;
    const protocolTokenAddress = process.env.PROTOCOL_TOKEN_ADDRESS;
    const maxPositionTotalAssetsDivisor = process.env.MAX_POSITION_TOTAL_ASSETS_DIVISOR;

    // Setup variables.
    const defaultAssetAddress = process.env.DEFAULT_ASSET_ADDRESS;
    const defaultAssetPath = process.env.DEFAULT_ASSET_PATH;

    // Conditional variables.
    if (CONFIG_STATE.environment === "hardhat" || CONFIG_STATE.environment === "localhost") {
        const [deployer] = await hre.ethers.getSigners();
        initialOwnerAddress = deployer.address;
    }

    // Structuring setup variables.
    const asset = defaultAssetAddress;
    const newRoute = { routeType: ROUTE_TYPE.UNISWAP_V3, path: defaultAssetPath };
    const state = "true";

    // Constructor arguments.
    const conduitConstructorArguments = [];
    const reservoirConstructorArguments = [];
    const entryPointConstructorArguments = [];

    // Initializer arguments.
    const conduitInitializerArguments = [
        initialOwnerAddress,
        managerAddress,
        slippageBps,
        backupAddress,
        protocolTokenAddress
    ];
    const reservoirInitializerArguments = [initialOwnerAddress];
    const entryPointInitializerArguments = [initialOwnerAddress, maxPositionTotalAssetsDivisor];

    // Logging tag.
    logTag("Modules");

    // Deploying.
    const conduitProxy = await deployProxy(conduitName, conduitInitializerArguments);

    // Intermediary steps.
    reservoirInitializerArguments.push(conduitProxy.proxyAddress);

    // Deploying.
    const reservoirProxy = await deployProxy(reservoirName, reservoirInitializerArguments);

    // Intermediary steps.
    entryPointInitializerArguments.push(conduitProxy.proxyAddress, reservoirProxy.proxyAddress);

    // Deploying.
    const entryPointProxy = await deployProxy(entryPointName, entryPointInitializerArguments);

    // Setting up.
    const conduitInstance = await hardhat.ethers.getContractAt(conduitName, conduitProxy.proxyAddress);
    const reservoirInstance = await hardhat.ethers.getContractAt(reservoirName, reservoirProxy.proxyAddress);

    const firstReservoirSetup = await conduitInstance.grantRole(AUTHORITY_ROLE, reservoirProxy.proxyAddress);
    await firstReservoirSetup.wait();

    const firstAssetSetup = await reservoirInstance.configureAsset(asset, newRoute, state);
    await firstAssetSetup.wait();

    const firstEntryPointSetup = await conduitInstance.grantRole(AUTHORITY_ROLE, entryPointProxy.proxyAddress);
    await firstEntryPointSetup.wait();

    const secondEntryPointSetup = await reservoirInstance.grantRole(AUTHORITY_ROLE, entryPointProxy.proxyAddress);
    await secondEntryPointSetup.wait();

    const thirdEntryPointSetup = await reservoirInstance.updateEntryPoint(entryPointProxy.proxyAddress);
    await thirdEntryPointSetup.wait();

    console.log("Setup complete");

    // Updating env.
    updateEnv("CONDUIT_ADDRESS", conduitProxy.proxyAddress);
    updateEnv("RESERVOIR_ADDRESS", reservoirProxy.proxyAddress);
    updateEnv("ENTRY_POINT_ADDRESS", entryPointProxy.proxyAddress);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyContract(conduitProxy.implementationAddress, conduitConstructorArguments);
    await verifyContract(reservoirProxy.implementationAddress, reservoirConstructorArguments);
    await verifyContract(entryPointProxy.implementationAddress, entryPointConstructorArguments);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyProxy(conduitProxy.proxyAddress);
    await verifyProxy(reservoirProxy.proxyAddress);
    await verifyProxy(entryPointProxy.proxyAddress);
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
