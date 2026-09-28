// Deploys the main contracts, i.e. the markets, behind uups proxies and registers them on the entry point.
//
// Every initializer argument is read from the environment. Each argument accepts a market specific variable that falls
// back to a shared one, e.g. `THRESHOLD_MARKET_DEFAULT_ASSET_ADDRESS` then `DEFAULT_ASSET_ADDRESS`. See `.env.example`.
//
// `DEPLOY_MARKETS` selects which markets to deploy, defaulting to all of them. Setting a market's deployment variable,
// e.g. `PLINKO_MARKET_ADDRESS`, reuses that deployment and only re-runs its configuration.

const {
    ROLES,
    context,
    deployContract,
    deployProxy,
    ensureRole,
    exportAddresses,
    format,
    log,
    runnable,
    save,
    section,
    simulate,
    skip,
    transact,
    verify
} = require("./utils/deployment");

const { flag, list, optionalAddress, requiredAddress, requiredFeeBps, requiredUint } = require("./utils/env");

const {
    batchPayload,
    buildPayloads,
    loadMultipliers,
    resolveFilters,
    resolveRowsPerTx
} = require("./utils/multipliers");

const { ethers } = require("hardhat");

const MARKETS = {
    termination: {
        contract: "TerminationMarket",
        prefix: "TERMINATION_MARKET",
        addressVariable: "TERMINATION_MARKET_ADDRESS",
        drand: true,
        argNames: ["initialOwner_", "signer_", "defaultAsset_", "entryPoint_"],
        args: (prefix, shared) => [
            requiredAddress([`${prefix}_INITIAL_OWNER_ADDRESS`, "INITIAL_OWNER_ADDRESS"], "termination market owner"),
            requiredAddress([`${prefix}_SIGNER_ADDRESS`, "SIGNER_ADDRESS"], "termination market signer"),
            shared.defaultAsset(prefix),
            shared.entryPoint(prefix)
        ]
    },
    threshold: {
        contract: "ThresholdMarket",
        prefix: "THRESHOLD_MARKET",
        addressVariable: "THRESHOLD_MARKET_ADDRESS",
        argNames: ["initialOwner_", "minLine_", "maxLine_", "defaultAsset_", "entryPoint_", "randomNumberService_"],
        args: (prefix, shared) => [
            requiredAddress([`${prefix}_INITIAL_OWNER_ADDRESS`, "INITIAL_OWNER_ADDRESS"], "threshold market owner"),
            requiredUint([`${prefix}_MIN_LINE`, "MIN_LINE"], "minimum line", { min: 1n }),
            requiredUint([`${prefix}_MAX_LINE`, "MAX_LINE"], "maximum line", { min: 1n }),
            shared.defaultAsset(prefix),
            shared.entryPoint(prefix),
            shared.randomNumberService(prefix)
        ]
    },
    blackjack: {
        contract: "BlackjackMarket",
        prefix: "BLACKJACK_MARKET",
        addressVariable: "BLACKJACK_MARKET_ADDRESS",
        ownerFromDeployer: true,
        drand: true,
        argNames: ["defaultAsset_", "caller", "signer_", "entryPoint_"],
        args: (prefix, shared) => [
            shared.defaultAsset(prefix),
            requiredAddress([`${prefix}_CALLER_ADDRESS`, "CALLER_ADDRESS"], "blackjack market caller"),
            requiredAddress([`${prefix}_SIGNER_ADDRESS`, "SIGNER_ADDRESS"], "blackjack market signer"),
            shared.entryPoint(prefix)
        ]
    },
    plinko: {
        contract: "PlinkoMarket",
        prefix: "PLINKO_MARKET",
        addressVariable: "PLINKO_MARKET_ADDRESS",
        ownerFromDeployer: true,
        argNames: ["defaultAsset_", "rng_", "entryPoint_"],
        args: (prefix, shared) => [
            shared.defaultAsset(prefix),
            shared.randomNumberService(prefix),
            shared.entryPoint(prefix)
        ],
        postDeploy: seedPlinkoMultipliers
    },
    holdem: {
        contract: "HoldemMarket",
        prefix: "HOLDEM_MARKET",
        addressVariable: "HOLDEM_MARKET_ADDRESS",
        ownerFromDeployer: true,
        drand: true,
        argNames: ["defaultAsset_", "caller", "signer_", "entryPoint_"],
        args: (prefix, shared) => [
            shared.defaultAsset(prefix),
            requiredAddress([`${prefix}_CALLER_ADDRESS`, "CALLER_ADDRESS"], "holdem market caller"),
            requiredAddress([`${prefix}_SIGNER_ADDRESS`, "SIGNER_ADDRESS"], "holdem market signer"),
            shared.entryPoint(prefix)
        ]
    },
    omaha: {
        contract: "OmahaMarket",
        prefix: "OMAHA_MARKET",
        addressVariable: "OMAHA_MARKET_ADDRESS",
        ownerFromDeployer: true,
        drand: true,
        argNames: ["defaultAsset_", "caller", "signer_", "entryPoint_"],
        args: (prefix, shared) => [
            shared.defaultAsset(prefix),
            requiredAddress([`${prefix}_CALLER_ADDRESS`, "CALLER_ADDRESS"], "omaha market caller"),
            requiredAddress([`${prefix}_SIGNER_ADDRESS`, "SIGNER_ADDRESS"], "omaha market signer"),
            shared.entryPoint(prefix)
        ]
    }
};

const shared = {
    defaultAsset: (prefix) =>
        requiredAddress([`${prefix}_DEFAULT_ASSET_ADDRESS`, "DEFAULT_ASSET_ADDRESS"], "default asset"),
    entryPoint: (prefix) => requiredAddress([`${prefix}_ENTRY_POINT_ADDRESS`, "ENTRY_POINT_ADDRESS"], "entry point"),
    randomNumberService: (prefix) =>
        requiredAddress(
            [`${prefix}_RANDOM_NUMBER_SERVICE_ADDRESS`, "RANDOM_NUMBER_SERVICE_ADDRESS"],
            "random number service"
        )
};

async function main() {
    section("PLAYMARKETS — MAIN CONTRACT DEPLOYMENT");

    const ctx = await context();

    const selected = list(["DEPLOY_MARKETS"], Object.keys(MARKETS));
    const unknown = selected.filter((name) => MARKETS[name] === undefined);

    if (unknown.length > 0) {
        throw new Error(
            `DEPLOY_MARKETS contains unknown markets: ${unknown.join(", ")}. ` +
                `Valid values are: ${Object.keys(MARKETS).join(", ")}`
        );
    }

    log(`Markets        : ${selected.length === 0 ? "none" : selected.join(", ")}`);

    const entryPointAddress = requiredAddress(["ENTRY_POINT_ADDRESS"], "entry point");
    const entryPoint = await ethers.getContractAt("EntryPoint", entryPointAddress, ctx.deployer);
    const configureMarkets = flag(["CONFIGURE_MARKETS"], true);
    const whitelistConsumers = flag(["WHITELIST_RANDOM_NUMBER_CONSUMERS"], true);
    const seedMultipliers = flag(["SEED_PLINKO_MULTIPLIERS"], true);
    const deployed = {};

    // Resolved up front so a misconfigured environment fails before anything is deployed.
    const plans = selected.map((name) => {
        const definition = MARKETS[name];

        return {
            name,
            definition,
            args: definition.args(definition.prefix, shared),
            maxExposureBps: requiredUint(
                [`${definition.prefix}_MAX_EXPOSURE_BPS`, "MAX_EXPOSURE_BPS"],
                `${name} maximum exposure bps`,
                { min: 10_000n }
            ),
            feeBps: requiredFeeBps([`${definition.prefix}_FEE_BPS`, "FEE_BPS"], `${name} fee bps`),
            initialOwner: requiredAddress(
                [`${definition.prefix}_INITIAL_OWNER_ADDRESS`, "INITIAL_OWNER_ADDRESS"],
                `${name} market owner`
            )
        };
    });

    // Shared by the drand markets.
    let drandVerifier;

    if (plans.some((plan) => plan.definition.drand)) {
        section("DRAND VERIFIER");

        drandVerifier = await deployContract(ctx, {
            contract: "DrandEvmnetVerifier",
            existing: optionalAddress(["DRAND_VERIFIER_ADDRESS"])
        });

        deployed.drandVerifier = drandVerifier;
    }

    for (const [index, plan] of plans.entries()) {
        const { args, definition, feeBps, initialOwner, maxExposureBps, name } = plan;

        section(`${index + 1}/${plans.length} — ${definition.contract.toUpperCase()}`);

        const market = await deployProxy(ctx, {
            contract: definition.contract,
            existing: optionalAddress([definition.addressVariable]),
            argNames: definition.argNames,
            args,
            libraries: definition.drand ? { DrandEvmnetVerifier: drandVerifier } : {}
        });

        const marketAddress = await market.getAddress();

        deployed[name] = marketAddress;

        // The markets that take no owner argument leave the deployer as their only owner.
        if (definition.ownerFromDeployer && initialOwner !== ctx.address) {
            await ensureRole(ctx, market, definition.contract, ROLES.OWNER, "OWNER", initialOwner);

            log(
                `  ! ${definition.contract} still grants the owner role to the deployer ${ctx.address}. ` +
                    `Renounce it manually once ${initialOwner} is confirmed.`
            );
        }

        await configureMarket(ctx, entryPoint, definition.contract, marketAddress, maxExposureBps, feeBps, {
            enabled: configureMarkets
        });

        await whitelistConsumer(ctx, definition, marketAddress, args, { enabled: whitelistConsumers });

        if (definition.postDeploy !== undefined) {
            await definition.postDeploy(ctx, market, { enabled: seedMultipliers });
        }
    }

    await verify(ctx);

    save(ctx, "main");

    exportAddresses(ctx, {
        ...(drandVerifier !== undefined ? { DRAND_VERIFIER_ADDRESS: drandVerifier } : {}),
        ...Object.fromEntries(plans.map((plan) => [plan.definition.addressVariable, deployed[plan.name]]))
    });

    return deployed;
}

async function configureMarket(ctx, entryPoint, label, marketAddress, maxExposureBps, feeBps, options) {
    const description = `EntryPoint.configureMarket(${marketAddress}, ${maxExposureBps}, ${format(feeBps)})`;

    if (!options.enabled) {
        skip(ctx, description, "CONFIGURE_MARKETS is false");

        return;
    }

    const args = [marketAddress, maxExposureBps, feeBps];
    const { error, ok } = await simulate(entryPoint, "configureMarket", args);

    if (!ok) {
        skip(
            ctx,
            description,
            `${error} — grant the deployer the owner role on the entry point, or run this manually`
        );

        return;
    }

    await transact(ctx, `${label} → ${description}`, () => entryPoint.configureMarket(...args, ctx.txOverrides));
}

async function seedPlinkoMultipliers(ctx, market, options) {
    const description = "PlinkoMarket.setAllMultipliers(docs/Multipliers.json)";

    if (!options.enabled) {
        skip(ctx, description, "SEED_PLINKO_MULTIPLIERS is false");

        return;
    }

    const rowsPerTx = resolveRowsPerTx();
    const { riskFilter, rowsFilter } = resolveFilters();

    // Validated before anything is sent, so a malformed table costs no gas.
    const payloads = buildPayloads(loadMultipliers(), riskFilter, rowsFilter);

    for (const payload of payloads) {
        for (const batch of batchPayload(payload, rowsPerTx)) {
            const args = [payload.risk, batch.rowCounts, batch.multipliersList];
            const label = `PlinkoMarket.setAllMultipliers(risk ${payload.risk}, rows ${batch.rowCounts.join(", ")})`;
            const { error, ok } = await simulate(market, "setAllMultipliers", args);

            if (!ok) {
                skip(ctx, label, `${error} — the deployer must hold the owner role on the market`);

                continue;
            }

            await transact(ctx, label, () => market.setAllMultipliers(...args, ctx.txOverrides));
        }
    }
}

async function whitelistConsumer(ctx, definition, marketAddress, args, options) {
    const serviceIndex = definition.argNames.findIndex((name) => ["rng_", "randomNumberService_"].includes(name));

    // Markets drawing from the drand beacon take no random number service.
    if (serviceIndex === -1) {
        return;
    }

    const serviceAddress = args[serviceIndex];
    const description = `IRandomNumberService(${serviceAddress}).setWhitelistedConsumer(${marketAddress}, true)`;

    if (!options.enabled) {
        skip(ctx, description, "WHITELIST_RANDOM_NUMBER_CONSUMERS is false");

        return;
    }

    if ((await ethers.provider.getCode(serviceAddress)) === "0x") {
        skip(ctx, description, `${serviceAddress} holds no code, check RANDOM_NUMBER_SERVICE_ADDRESS`);

        return;
    }

    const service = await ethers.getContractAt("IRandomNumberService", serviceAddress, ctx.deployer);
    const { error, ok } = await simulate(service, "setWhitelistedConsumer", [marketAddress, true]);

    if (!ok) {
        skip(ctx, description, `${error} — ask the owner of the random number service to run this`);

        return;
    }

    await transact(ctx, description, () => service.setWhitelistedConsumer(marketAddress, true, ctx.txOverrides));
}

runnable(module, main);

module.exports = { main };
