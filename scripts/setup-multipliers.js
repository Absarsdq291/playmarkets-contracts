const hardhat = require("hardhat");
const path = require("path");

const { LOG_TYPE } = require("./config/common/types");
const { initialize } = require("./config/core/bootstrap");
const { getFeeData } = require("./config/utils/chain");
const { logNewLine } = require("./config/utils/tools");

const {
    MULTIPLIERS_FILE,
    batchPayload,
    buildPayloads,
    loadMultipliers,
    resolveFilters,
    resolveRowsPerTx
} = require("./utils/multipliers");

const { deploymentEnvironment, resolve } = require("./utils/env");

const setupMultipliers = async () => {
    // Initializing.
    let feeDataLogType = LOG_TYPE.PRIMARY_QUIET;
    const { txType } = await initialize({ feeDataLogType: feeDataLogType });

    // Definition variables.
    const contractName = "PlinkoMarket";

    // Setup variables. `PLINKO_MARKET_ADDRESS` is what `deploy-main.js` reports and writes into `.env`, suffixed
    // with the environment, e.g. `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2`, which `resolve` reads before the shared one.
    const environment = deploymentEnvironment();
    const proxyAddress = resolve(["PLINKO_MARKET_ADDRESS"])?.value;
    const dryRun = process.env.DRY_RUN === "true";
    const rowsPerTx = resolveRowsPerTx();

    // Optional filters, defaulting to every risk and every row count in the file.
    const { riskFilter, rowsFilter } = resolveFilters();

    if (!proxyAddress) {
        throw new Error(`Error: missing \`PLINKO_MARKET_ADDRESS\` for the ${environment} environment`);
    }

    // Building and validating the payloads before touching the chain.
    const payloads = buildPayloads(loadMultipliers(), riskFilter, rowsFilter);

    // Separating logs.
    logNewLine();

    // Logging the seeding plan.
    console.log("Deployment environment:", environment);
    console.log("Contract:", proxyAddress);
    console.log("Source:", path.relative(process.cwd(), MULTIPLIERS_FILE));

    for (const payload of payloads) {
        console.log(`Risk ${payload.risk}: rows ${payload.rowCounts.join(", ")}`);
    }

    if (dryRun) {
        // Separating logs.
        logNewLine();

        console.log("Dry run: skipping transactions.");

        return;
    }

    // Getting fee data and logging gas price.
    feeDataLogType = LOG_TYPE.SECONDARY_QUIET;
    const feeData = await getFeeData({ feeDataLogType: feeDataLogType });

    // Getting contract instance.
    const plinkoMarket = await hardhat.ethers.getContractAt(contractName, proxyAddress);

    // Setting multipliers, one transaction per batch of row counts.
    for (const payload of payloads) {
        const batches = batchPayload(payload, rowsPerTx);

        for (const batch of batches) {
            // Separating logs.
            logNewLine();

            console.log(`Setting multipliers for risk ${payload.risk}, rows ${batch.rowCounts.join(", ")}`);

            // Sending transaction.
            const tx = await plinkoMarket.setAllMultipliers(payload.risk, batch.rowCounts, batch.multipliersList, {
                type: txType,
                ...feeData
            });

            console.log("Tx hash:", tx.hash);

            // Waiting for confirmation.
            const receipt = await tx.wait();

            console.log("Block:", receipt.blockNumber, "| Gas used:", receipt.gasUsed.toString());
        }
    }

    // Separating logs.
    logNewLine();

    console.log("Multipliers set.");

    // Exiting.
    process.exit();
};

setupMultipliers().catch((error) => {
    // Logging error.
    console.error(error);

    // Exiting with failure.
    process.exitCode = 1;
    process.exit();
});
