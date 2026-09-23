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
    const conduitName = "Conduit";
    const reservoirName = "Reservoir";
    const entryPointName = "EntryPoint";

    // Conditional variables.
    if (CONFIG_STATE.environment === "hardhat" || CONFIG_STATE.environment === "localhost") {
        const [deployer] = await hre.ethers.getSigners();
        initialOwnerAddress = deployer.address;
    }

    // Upgrade variables.
    const conduitProxyAddress = process.env.CONDUIT_ADDRESS;
    const reservoirProxyAddress = process.env.RESERVOIR_ADDRESS;
    const entryPointProxyAddress = process.env.ENTRY_POINT_ADDRESS;

    // Constructor arguments.
    const conduitConstructorArguments = [];
    const reservoirConstructorArguments = [];
    const entryPointConstructorArguments = [];

    // Upgrading.
    const newConduitImplementationAddress = await upgradeProxy(
        conduitName,
        conduitProxyAddress,
        conduitConstructorArguments
    );
    const newReservoirImplementationAddress = await upgradeProxy(
        reservoirName,
        reservoirProxyAddress,
        reservoirConstructorArguments
    );
    const newEntryPointImplementationAddress = await upgradeProxy(
        entryPointName,
        entryPointProxyAddress,
        entryPointConstructorArguments
    );

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyContract(newConduitImplementationAddress, conduitConstructorArguments);
    await verifyContract(newReservoirImplementationAddress, reservoirConstructorArguments);
    await verifyContract(newEntryPointImplementationAddress, entryPointConstructorArguments);

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying.
    await verifyProxy(conduitProxyAddress);
    await verifyProxy(reservoirProxyAddress);
    await verifyProxy(entryPointProxyAddress);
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
