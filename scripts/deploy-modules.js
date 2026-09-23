// Deploys the protocol modules, i.e. the conduit, the reservoir and the entry point, behind uups proxies and wires them
// together.
//
// Every initializer argument is read from the environment. See `.env.example` for the exact variable per argument.
//
// The three modules reference each other, so the order below is the only one that resolves the cycle:
//
// 1. `Conduit.initialize` needs no other module.
// 2. `Reservoir.initialize` needs the conduit.
// 3. `EntryPoint.initialize` needs the conduit and the reservoir.
// 4. The entry point is granted the authority role on the conduit and the reservoir afterwards. Neither initializer
// takes the entry point, so the grants have to be made by their owner once its address is known.
//
// Setting `CONDUIT_ADDRESS`, `RESERVOIR_ADDRESS` or `ENTRY_POINT_ADDRESS` reuses that deployment instead of deploying a
// new one, which makes the script safe to re-run when only one module is missing.

const {
    ROLES,
    context,
    deployProxy,
    ensureRole,
    exportAddresses,
    log,
    runnable,
    save,
    section,
    simulate,
    skip,
    transact,
    verify
} = require("./utils/deployment");

const { flag, optionalAddress, optionalRoute, requiredAddress, requiredUint } = require("./utils/env");

async function main() {
    section("PLAYMARKETS — MODULE DEPLOYMENT");

    const ctx = await context();

    // Resolved up front so a misconfigured environment fails before anything is deployed.
    const config = {
        conduit: {
            initialOwner: requiredAddress(["CONDUIT_INITIAL_OWNER_ADDRESS", "INITIAL_OWNER_ADDRESS"], "conduit owner"),
            manager: requiredAddress(["CONDUIT_MANAGER_ADDRESS", "MANAGER_ADDRESS"], "conduit manager"),
            slippageBps: requiredUint(["CONDUIT_SLIPPAGE_BPS", "SLIPPAGE_BPS"], "conduit slippage bps", {
                min: 1n,
                max: 9_999n
            }),
            backup: requiredAddress(["CONDUIT_BACKUP_ADDRESS", "BACKUP_ADDRESS"], "conduit backup"),
            protocolToken: requiredAddress(
                ["CONDUIT_PROTOCOL_TOKEN_ADDRESS", "PROTOCOL_TOKEN_ADDRESS"],
                "conduit protocol token"
            )
        },
        reservoir: {
            initialOwner: requiredAddress(
                ["RESERVOIR_INITIAL_OWNER_ADDRESS", "INITIAL_OWNER_ADDRESS"],
                "reservoir owner"
            )
        },
        entryPoint: {
            initialOwner: requiredAddress(
                ["ENTRY_POINT_INITIAL_OWNER_ADDRESS", "INITIAL_OWNER_ADDRESS"],
                "entry point owner"
            ),
            maxPositionTotalAssetsDivisor: requiredUint(
                ["ENTRY_POINT_MAX_POSITION_TOTAL_ASSETS_DIVISOR", "MAX_POSITION_TOTAL_ASSETS_DIVISOR"],
                "entry point maximum position total assets divisor",
                { min: 1n }
            )
        },
        defaultAsset: optionalAddress(["DEFAULT_ASSET_ADDRESS"]),
        defaultAssetRoute: optionalRoute(["DEFAULT_ASSET_ROUTE_TYPE"], ["DEFAULT_ASSET_PATH"], "default asset route"),
        registerDefaultAsset: flag(["REGISTER_DEFAULT_ASSET"], true)
    };

    /* ========================== CONDUIT ========================== */

    section("1/4 — CONDUIT");

    const conduit = await deployProxy(ctx, {
        contract: "Conduit",
        existing: optionalAddress(["CONDUIT_ADDRESS"]),
        argNames: ["initialOwner_", "manager_", "slippageBps_", "backup_", "protocolToken_"],
        args: [
            config.conduit.initialOwner,
            config.conduit.manager,
            config.conduit.slippageBps,
            config.conduit.backup,
            config.conduit.protocolToken
        ]
    });

    const conduitAddress = await conduit.getAddress();

    /* ========================== RESERVOIR ========================== */

    section("2/4 — RESERVOIR");

    const reservoir = await deployProxy(ctx, {
        contract: "Reservoir",
        existing: optionalAddress(["RESERVOIR_ADDRESS"]),
        argNames: ["initialOwner_", "conduit_"],
        args: [config.reservoir.initialOwner, optionalAddress(["RESERVOIR_CONDUIT_ADDRESS"]) ?? conduitAddress]
    });

    const reservoirAddress = await reservoir.getAddress();

    /* ========================== ENTRY POINT ========================== */

    section("3/4 — ENTRY POINT");

    const entryPoint = await deployProxy(ctx, {
        contract: "EntryPoint",
        existing: optionalAddress(["ENTRY_POINT_ADDRESS"]),
        argNames: ["initialOwner_", "maxPositionTotalAssetsDivisor_", "conduit_", "reservoir_"],
        args: [
            config.entryPoint.initialOwner,
            config.entryPoint.maxPositionTotalAssetsDivisor,
            optionalAddress(["ENTRY_POINT_CONDUIT_ADDRESS"]) ?? conduitAddress,
            optionalAddress(["ENTRY_POINT_RESERVOIR_ADDRESS"]) ?? reservoirAddress
        ]
    });

    const entryPointAddress = await entryPoint.getAddress();

    /* ========================== WIRING ========================== */

    section("4/4 — WIRING");

    // `Conduit.accept` requires the authority role, which the entry point calls to collect the conduit fee.
    await ensureRole(ctx, conduit, "Conduit", ROLES.AUTHORITY, "AUTHORITY", entryPointAddress);

    // `Reservoir.absorb` and `Reservoir.disburse` require the authority role, both of which the entry point calls.
    await ensureRole(ctx, reservoir, "Reservoir", ROLES.AUTHORITY, "AUTHORITY", entryPointAddress);

    // The reservoir forwards routes to the conduit in `configureAsset`, which requires the authority role.
    await ensureRole(ctx, conduit, "Conduit", ROLES.AUTHORITY, "AUTHORITY", reservoirAddress);

    await registerDefaultAsset(ctx, reservoir, config);

    /* ========================== REPORT ========================== */

    await verify(ctx);

    save(ctx, "modules");

    exportAddresses(ctx, {
        CONDUIT_ADDRESS: conduitAddress,
        RESERVOIR_ADDRESS: reservoirAddress,
        ENTRY_POINT_ADDRESS: entryPointAddress
    });

    return { conduit: conduitAddress, reservoir: reservoirAddress, entryPoint: entryPointAddress };
}

async function registerDefaultAsset(ctx, reservoir, config) {
    const { defaultAsset, defaultAssetRoute, registerDefaultAsset: enabled } = config;
    const description = `Reservoir.configureAsset(${defaultAsset ?? "?"}, route, true)`;

    if (!enabled) {
        skip(ctx, description, "REGISTER_DEFAULT_ASSET is false");

        return;
    }

    if (defaultAsset === undefined) {
        skip(ctx, description, "DEFAULT_ASSET_ADDRESS is not set");

        return;
    }

    if (defaultAssetRoute === undefined) {
        skip(ctx, description, "DEFAULT_ASSET_PATH is not set");

        return;
    }

    if (await reservoir.isAsset(defaultAsset)) {
        skip(ctx, description, "asset is already registered");

        return;
    }

    const route = [defaultAssetRoute.routeType, defaultAssetRoute.path];

    log(`  route type ${defaultAssetRoute.routeType}, path ${defaultAssetRoute.path}`);

    const { error, ok } = await simulate(reservoir, "configureAsset", [defaultAsset, route, true]);

    if (!ok) {
        skip(ctx, description, error);

        return;
    }

    await transact(ctx, description, () => reservoir.configureAsset(defaultAsset, route, true, ctx.txOverrides));
}

runnable(module, main);

module.exports = { main };
