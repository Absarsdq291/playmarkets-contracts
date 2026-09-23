// Upgrades the implementations behind the module proxies, i.e. the conduit, the reservoir and the entry point.
//
// `UPGRADE_MODULES` selects which modules to upgrade, i.e. any comma separated subset of
// "conduit,reservoir,entryPoint". Defaults to all of them.
//
// The proxy address is unchanged by an upgrade, so nothing is written back to the environment. The proxies are read
// per environment, i.e. the environment suffixed variable first and the shared one after, e.g.
// `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2` then `PLINKO_MARKET_ADDRESS`, see `scripts/utils/env.js`. Each module is
// skipped when its address variable is empty for the environment, which keeps a partial deployment from aborting the
// run.

const { configure } = require("./helpers/config/config");
const { verifyContract, verifyProxy } = require("./helpers/libraries/auxiliary");
const { upgradeProxy } = require("./helpers/libraries/workflows");
const { LOG_TYPE } = require("./helpers/shared/types");
const { wait } = require("./helpers/utils/tools");

const { deploymentEnvironment, resolve } = require("./utils/env");

// Every upgradeable module, keyed by the name accepted in `UPGRADE_MODULES`.
const MODULES = {
    conduit: { contract: "Conduit", addressVariable: "CONDUIT_ADDRESS" },
    reservoir: { contract: "Reservoir", addressVariable: "RESERVOIR_ADDRESS" },
    entrypoint: { contract: "EntryPoint", addressVariable: "ENTRY_POINT_ADDRESS" }
};

const upgrade = async () => {
    // Configuring.
    const feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    await configure({ feeDataLogType: feeDataLogType });

    // Getting the selected modules.
    const selected = (process.env.UPGRADE_MODULES || Object.keys(MODULES).join(","))
        .split(",")
        .map((name) => name.trim().toLowerCase())
        .filter((name) => name !== "");

    // Validating the selection before anything is upgraded.
    const unknown = selected.filter((name) => MODULES[name] === undefined);

    if (unknown.length > 0) {
        throw new Error(
            `UPGRADE_MODULES contains unknown modules: ${unknown.join(", ")}. ` +
                `Valid values are: ${Object.keys(MODULES).join(", ")}`
        );
    }

    // Resolving the proxies up front so a missing address fails before anything is upgraded.
    const environment = deploymentEnvironment();
    const targets = [];

    console.log("Deployment environment:", environment);

    for (const name of selected) {
        const { addressVariable, contract } = MODULES[name];
        const proxyAddress = resolve([addressVariable])?.value;

        if (!proxyAddress) {
            console.log(`Skipping ${contract}, ${addressVariable} is not set for ${environment}`);

            continue;
        }

        targets.push({ contract: contract, proxyAddress: proxyAddress, constructorArguments: [] });
    }

    if (targets.length === 0) {
        throw new Error("No modules to upgrade. Set the address variables of the modules to upgrade.");
    }

    console.log("Upgrading:", targets.map((target) => target.contract).join(", "));

    // Upgrading.
    for (const target of targets) {
        target.implementationAddress = await upgradeProxy(
            target.contract,
            target.proxyAddress,
            target.constructorArguments
        );
    }

    // Waiting for block explorer.
    await wait("30 seconds");

    // Verifying the new implementations.
    for (const target of targets) {
        await verifyContract(target.implementationAddress, target.constructorArguments);
    }

    // Waiting for block explorer.
    await wait("30 seconds");

    // Linking each proxy to its new implementation.
    for (const target of targets) {
        await verifyProxy(target.proxyAddress);
    }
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
