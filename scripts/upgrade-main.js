// Upgrades the implementations behind the main contract proxies, i.e. the markets.
//
// `UPGRADE_MARKETS` selects which markets to upgrade, i.e. any comma separated subset of
// "termination,threshold,blackjack,plinko,holdem,omaha". Defaults to all of them, so upgrading a single market is
// `UPGRADE_MARKETS=plinko npm run upgrade-main-development`.
//
// The proxy address is unchanged by an upgrade, so nothing is written back to the environment. The proxies are read
// per environment, i.e. the environment suffixed variable first and the shared one after, e.g.
// `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2` then `PLINKO_MARKET_ADDRESS`, see `scripts/utils/env.js`. Each market is
// skipped when its address variable is empty for the environment, which keeps a partial deployment from aborting the
// run.

const { configure } = require("./helpers/config/config");
const { verifyContract, verifyProxy } = require("./helpers/libraries/auxiliary");
const { upgradeProxy } = require("./helpers/libraries/workflows");
const { LOG_TYPE } = require("./helpers/shared/types");
const { wait } = require("./helpers/utils/tools");

const { deploymentEnvironment, resolve } = require("./utils/env");

// Every upgradeable main contract, keyed by the name accepted in `UPGRADE_MARKETS`.
// `drand` markets link the verifier at `DRAND_VERIFIER_ADDRESS`.
const MARKETS = {
    termination: { contract: "TerminationMarket", addressVariable: "TERMINATION_MARKET_ADDRESS", drand: true },
    threshold: { contract: "ThresholdMarket", addressVariable: "THRESHOLD_MARKET_ADDRESS" },
    blackjack: { contract: "BlackjackMarket", addressVariable: "BLACKJACK_MARKET_ADDRESS", drand: true },
    plinko: { contract: "PlinkoMarket", addressVariable: "PLINKO_MARKET_ADDRESS" },
    holdem: { contract: "HoldemMarket", addressVariable: "HOLDEM_MARKET_ADDRESS", drand: true },
    omaha: { contract: "OmahaMarket", addressVariable: "OMAHA_MARKET_ADDRESS", drand: true }
};

const upgrade = async () => {
    // Configuring.
    const feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    await configure({ feeDataLogType: feeDataLogType });

    // Getting the selected markets.
    const selected = (process.env.UPGRADE_MARKETS || Object.keys(MARKETS).join(","))
        .split(",")
        .map((name) => name.trim().toLowerCase())
        .filter((name) => name !== "");

    // Validating the selection before anything is upgraded.
    const unknown = selected.filter((name) => MARKETS[name] === undefined);

    if (unknown.length > 0) {
        throw new Error(
            `UPGRADE_MARKETS contains unknown markets: ${unknown.join(", ")}. ` +
                `Valid values are: ${Object.keys(MARKETS).join(", ")}`
        );
    }

    // Resolving the proxies up front so a missing address fails before anything is upgraded.
    const environment = deploymentEnvironment();
    const targets = [];

    console.log("Deployment environment:", environment);

    for (const name of selected) {
        const { addressVariable, contract, drand } = MARKETS[name];
        const proxyAddress = resolve([addressVariable])?.value;

        if (!proxyAddress) {
            console.log(`Skipping ${contract}, ${addressVariable} is not set for ${environment}`);

            continue;
        }

        let libraries = {};

        if (drand) {
            const drandVerifier = resolve(["DRAND_VERIFIER_ADDRESS"])?.value;

            if (!drandVerifier) {
                throw new Error(`${contract} links the drand verifier, set DRAND_VERIFIER_ADDRESS for ${environment}`);
            }

            libraries = { DrandEvmnetVerifier: drandVerifier };
        }

        targets.push({ contract: contract, proxyAddress: proxyAddress, constructorArguments: [], libraries });
    }

    if (targets.length === 0) {
        throw new Error("No markets to upgrade. Set the address variables of the markets to upgrade.");
    }

    console.log("Upgrading:", targets.map((target) => target.contract).join(", "));

    // Upgrading.
    for (const target of targets) {
        target.implementationAddress = await upgradeProxy(
            target.contract,
            target.proxyAddress,
            target.constructorArguments,
            "",
            [],
            target.libraries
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
