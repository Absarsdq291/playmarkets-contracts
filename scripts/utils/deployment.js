// Shared deployment helpers, i.e. gas policy, uups proxy deployment, role management, bookkeeping and reporting.

const fs = require("fs");
const path = require("path");

const hre = require("hardhat");
const { ethers, network, upgrades } = hre;

const { deploymentEnvironment, flag, optionalUint, resolve, scopedName, updateEnv } = require("./env");

// Role identifiers as declared in `contracts/shared/Constants.sol`.
//
// NOTE: These are copied verbatim from the constants file rather than derived with `keccak256`, since `_OPERATOR_ROLE`
// does not match the hash of its documented preimage.
const ROLES = {
    AUTHORITY: "0x8b16b0b80f67879a61157c5541d94886825d45098bee58e37e2d2e87b2fe367b",
    CALLER: "0x19efed7511dad497f336fbaa05740ad432d42bb8e64228479f57ef6936bb2a9c",
    MANAGER: "0x6d439300980e333f0256d64be2c9f67e86f4493ce25f82498d6db7f4be3d9e6f",
    OPERATOR: "0x97667070c54ef182b0f5858b034beac1b6f3089aa2d3188bb1e8929f4fa9b929",
    OWNER: "0x929f3fd6848015f83b9210c89f7744e3941acae1195c8bf9f5798c090dc8f497"
};

// Networks on which contract verification and deployment files are skipped.
const LOCAL_NETWORKS = ["hardhat", "localhost"];

async function context() {
    const [deployer] = await ethers.getSigners();

    if (deployer === undefined) {
        throw new Error(`No signer available on network "${network.name}". Check the configured private key.`);
    }

    const { chainId, name } = await ethers.provider.getNetwork();
    const balance = await ethers.provider.getBalance(deployer.address);

    const ctx = {
        deployer,
        address: deployer.address,
        chainId: chainId.toString(),
        networkName: network.name,
        chainName: name,
        // Declared per branch rather than derived from the network, since one network entry serves more than one
        // environment. It scopes both the addresses written to `.env` and the deployment record file.
        environment: deploymentEnvironment(),
        isLocal: LOCAL_NETWORKS.includes(network.name),
        balance,
        txOverrides: await resolveTxOverrides(),
        record: { contracts: {}, actions: [] }
    };

    log(`Environment    : ${ctx.environment}`);
    log(`Network        : ${ctx.networkName} (chainId ${ctx.chainId})`);
    log(`Deployer       : ${ctx.address}`);
    log(`Balance        : ${ethers.formatEther(balance)} ETH`);
    log(
        `Gas overrides  : ${Object.keys(ctx.txOverrides).length === 0 ? "provider defaults" : format(ctx.txOverrides)}`
    );

    if (balance === 0n && !ctx.isLocal) {
        throw new Error("Deployer has a zero balance.");
    }

    return ctx;
}

// Resolves the gas policy from `TX_TYPE_STATIC`, `GAS_PRICE_INCREMENT_FACTOR` and `GAS_PRICE_THRESHOLD`.
//
// Returns an empty object when none of the variables is set, which leaves fee selection to the provider. The
// threshold is denominated in gwei and aborts the run when the fee to be paid exceeds it.
async function resolveTxOverrides() {
    const isStatic = flag(["TX_TYPE_STATIC"], false);
    const factorEntry = resolve(["GAS_PRICE_INCREMENT_FACTOR"]);
    const thresholdGwei = optionalUint(["GAS_PRICE_THRESHOLD"], "gas price threshold in gwei");

    if (!isStatic && factorEntry === undefined && thresholdGwei === undefined) {
        return {};
    }

    const factorBps = parseFactorBps(factorEntry);
    const feeData = await ethers.provider.getFeeData();
    const overrides = {};

    if (isStatic) {
        if (feeData.gasPrice === null) {
            throw new Error("Provider did not return a gas price, cannot honour TX_TYPE_STATIC.");
        }

        overrides.gasPrice = scale(feeData.gasPrice, factorBps);
    } else {
        if (feeData.maxFeePerGas === null || feeData.maxPriorityFeePerGas === null) {
            throw new Error("Provider did not return eip-1559 fees. Set TX_TYPE_STATIC=true for legacy transactions.");
        }

        overrides.maxFeePerGas = scale(feeData.maxFeePerGas, factorBps);
        overrides.maxPriorityFeePerGas = scale(feeData.maxPriorityFeePerGas, factorBps);
    }

    if (thresholdGwei !== undefined) {
        const threshold = thresholdGwei * 1_000_000_000n;
        const effective = overrides.gasPrice ?? overrides.maxFeePerGas;

        if (effective > threshold) {
            throw new Error(
                `Gas price ${ethers.formatUnits(effective, "gwei")} gwei exceeds GAS_PRICE_THRESHOLD of ` +
                    `${thresholdGwei} gwei. Retry later or raise the threshold.`
            );
        }
    }

    return overrides;
}

function parseFactorBps(entry) {
    if (entry === undefined) {
        return 10_000n;
    }

    const factor = Number(entry.value);

    if (!Number.isFinite(factor) || factor <= 0) {
        throw new Error(`${entry.name} must be a positive number, got "${entry.value}"`);
    }

    return BigInt(Math.round(factor * 10_000));
}

function scale(value, factorBps) {
    return (value * factorBps) / 10_000n;
}

// Deploys a contract or library, or reuses `existing`.
async function deployContract(ctx, spec) {
    const { contract, existing, label = spec.contract } = spec;

    if (existing !== undefined) {
        log(`\n${label}: reusing ${existing}`);

        ctx.record.contracts[contract] = { ...(ctx.record.contracts[contract] ?? {}), address: existing, reused: true };

        return existing;
    }

    log(`\n${label}: deploying`);

    const factory = await ethers.getContractFactory(contract, ctx.deployer);
    const instance = await factory.deploy(ctx.txOverrides);

    await instance.waitForDeployment();

    const address = await instance.getAddress();
    const receipt = await instance.deploymentTransaction()?.wait();

    log(`  address        = ${address}`);
    log(`  tx             = ${receipt?.hash ?? "n/a"} (gas ${receipt?.gasUsed ?? "n/a"})`);

    ctx.record.contracts[contract] = { address, reused: false };

    return address;
}

// Deploys a uups proxy, or reuses an already deployed one when `existing` is given.
async function deployProxy(ctx, spec) {
    const { args, contract, argNames = [], existing, label = spec.contract, libraries = {} } = spec;
    const factory = await ethers.getContractFactory(contract, { signer: ctx.deployer, libraries });

    if (existing !== undefined) {
        log(`\n${label}: reusing ${existing}`);

        ctx.record.contracts[contract] = { ...(ctx.record.contracts[contract] ?? {}), proxy: existing, reused: true };

        return factory.attach(existing);
    }

    log(`\n${label}: deploying with initializer arguments`);

    args.forEach((arg, index) => log(`  ${argNames[index] ?? `arg${index}`} = ${format(arg)}`));

    const instance = await upgrades.deployProxy(factory, args, {
        kind: "uups",
        initializer: "initialize",
        txOverrides: ctx.txOverrides,
        // The drand verifier is stateless, so linking it is safe.
        unsafeAllow: Object.keys(libraries).length > 0 ? ["external-library-linking"] : []
    });

    await instance.waitForDeployment();

    const proxy = await instance.getAddress();
    const implementation = await upgrades.erc1967.getImplementationAddress(proxy);
    const receipt = await instance.deploymentTransaction()?.wait();

    log(`  proxy          = ${proxy}`);
    log(`  implementation = ${implementation}`);
    log(`  tx             = ${receipt?.hash ?? "n/a"} (gas ${receipt?.gasUsed ?? "n/a"})`);

    ctx.record.contracts[contract] = {
        proxy,
        implementation,
        // Recorded so a subgraph can be pointed at the deployment without querying the explorer for it.
        startBlock: receipt?.blockNumber,
        reused: false,
        initializer: Object.fromEntries(args.map((arg, index) => [argNames[index] ?? `arg${index}`, format(arg)]))
    };

    return instance;
}

// Sends a transaction and waits for its receipt.
async function transact(ctx, description, send) {
    log(`  → ${description}`);

    const tx = await send();
    const receipt = await tx.wait();

    log(`    tx ${receipt.hash} (gas ${receipt.gasUsed})`);

    ctx.record.actions.push({ description, tx: receipt.hash });

    return receipt;
}

function skip(ctx, description, reason) {
    log(`  ⊘ ${description} — skipped: ${reason}`);

    ctx.record.actions.push({ description, skipped: reason });
}

// Grants a role when the target does not already hold it.
async function ensureRole(ctx, contract, contractLabel, role, roleLabel, account) {
    const description = `${contractLabel}.grantRole(${roleLabel}, ${account})`;

    if (await contract.hasRole(role, account)) {
        skip(ctx, description, "already granted");

        return;
    }

    if (!(await contract.hasRole(ROLES.OWNER, ctx.address))) {
        skip(ctx, description, `deployer is not an owner of ${contractLabel}, run this manually`);

        return;
    }

    await transact(ctx, description, () => contract.grantRole(role, account, ctx.txOverrides));
}

async function simulate(contract, method, args) {
    try {
        await contract[method].staticCall(...args);

        return { ok: true };
    } catch (error) {
        return { ok: false, error: describeError(contract, error) };
    }
}

function describeError(contract, error) {
    const data = error?.data ?? error?.info?.error?.data ?? error?.error?.data;

    if (typeof data === "string" && data.startsWith("0x") && data.length >= 10) {
        const decoded = contract.interface.getError(data.slice(0, 10));

        if (decoded !== null) {
            return decoded.name;
        }
    }

    return error?.shortMessage ?? error?.reason ?? error?.message ?? String(error);
}

// Verifies deployed contracts on the configured block explorer.
//
// The proxy address is what gets passed to `verify:verify`, never the implementation. `@openzeppelin/hardhat-upgrades`
// overrides the `verify:etherscan` subtask that it delegates to, so handing it a uups proxy verifies the proxy
// contract, verifies the implementation behind it and links the two on the explorer. Passing the implementation
// instead only verifies the implementation and leaves the proxy unverified and unlinked.
//
// Failures are reported but never thrown, since the addresses are already committed on chain by this point.
async function verifyContracts(contracts) {
    const verified = [];
    const failed = [];

    for (const [name, entry] of Object.entries(contracts)) {
        const address = entry.proxy ?? entry.implementation ?? entry.address;

        if (address === undefined) {
            continue;
        }

        log(`\n  ${name} at ${address}`);

        try {
            await hre.run("verify:verify", { address, constructorArguments: [] });

            log(`  ✓ ${name}`);
            verified.push(name);
        } catch (error) {
            const message = error?.message ?? String(error);

            // A contract that someone already verified is a success, not a failure.
            if (/already verified/i.test(message)) {
                log(`  ✓ ${name} (already verified)`);
                verified.push(name);
            } else {
                log(`  ✗ ${name}: ${message}`);
                failed.push(name);
            }
        }
    }

    return { verified, failed };
}

// Verifies everything deployed in this run, when `VERIFY_CONTRACTS` is enabled.
async function verify(ctx) {
    if (!flag(["VERIFY_CONTRACTS"], false)) {
        return;
    }

    if (ctx.isLocal) {
        log("\nVerification skipped on a local network.");

        return;
    }

    log("\nVerifying proxies and their implementations");

    const { failed, verified } = await verifyContracts(ctx.record.contracts);

    log(`\n  ${verified.length} verified, ${failed.length} failed`);

    if (failed.length > 0) {
        log(`  Re-run just the verification with: npm run verify-${ctx.networkName}`);
    }
}

// Writes the deployment record to `docs/deployments/<stage>-<environment>-<chainId>.json`, merging it with any
// previous run of the same stage.
//
// One file per stage and environment rather than one per network, so re-running a single stage cannot drop what
// another stage recorded, and a deployment to one environment cannot overwrite the record of another sharing the
// same network entry. This branch writes `docs/deployments/main-development-v2-<chainId>.json` and
// `docs/deployments/modules-development-v2-<chainId>.json`.
function save(ctx, stage) {
    if (ctx.isLocal) {
        return undefined;
    }

    const directory = path.join(__dirname, "..", "..", "docs", "deployments");
    const file = path.join(directory, `${stage}-${ctx.environment}-${ctx.chainId}.json`);

    fs.mkdirSync(directory, { recursive: true });

    const previous = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, "utf8")) : {};

    const merged = {
        ...previous,
        stage,
        environment: ctx.environment,
        network: ctx.networkName,
        chainId: ctx.chainId,
        deployer: ctx.address,
        timestamp: new Date().toISOString(),
        contracts: { ...(previous.contracts ?? {}), ...ctx.record.contracts },
        actions: ctx.record.actions
    };

    fs.writeFileSync(file, `${JSON.stringify(merged, null, 4)}\n`);

    log(`\nDeployment record written to ${path.relative(process.cwd(), file)}`);

    return file;
}

// Writes the deployed addresses into `.env`, and exports them into `process.env` so a subsequent stage in the same
// run picks them up without re-reading the file.
//
// Skipped on local networks, whose addresses are thrown away with the chain. `updateEnv` rewrites the existing
// line when the variable is already present and appends it otherwise, so the file keeps its layout and comments.
//
// Names are written with the suffix of the environment being deployed to, e.g. `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2`
// on this branch, so the environments do not overwrite each other. The unsuffixed name is exported into `process.env`
// as well, but never written to the file, since resolution falls back to it.
function exportAddresses(ctx, entries) {
    const scoped = {};

    for (const [name, address] of Object.entries(entries)) {
        process.env[name] = address;
        process.env[scopedName(name)] = address;

        scoped[scopedName(name)] = address;
    }

    if (ctx.isLocal) {
        log("\nDeployed addresses, not written to .env on a local network");

        for (const [name, address] of Object.entries(scoped)) {
            log(`${name}=${address}`);
        }

        return;
    }

    try {
        updateEnv(scoped);

        log(`\nWritten to .env for the ${ctx.environment} environment`);
    } catch (error) {
        log(`\nCould not write to .env (${error?.message ?? error}), add the following by hand`);
    }

    for (const [name, address] of Object.entries(scoped)) {
        log(`${name}=${address}`);
    }
}

function format(value) {
    if (typeof value === "bigint") {
        return value.toString();
    }

    if (Array.isArray(value)) {
        return `[${value.map(format).join(", ")}]`;
    }

    if (value !== null && typeof value === "object") {
        return `{ ${Object.entries(value)
            .map(([key, item]) => `${key}: ${format(item)}`)
            .join(", ")} }`;
    }

    return String(value);
}

function log(message) {
    console.log(message);
}

function section(title) {
    log(`\n${"=".repeat(80)}\n${title}\n${"=".repeat(80)}`);
}

// Wraps a script entry point so it can be run directly with `hardhat run` or imported by another script.
function runnable(module, main) {
    if (require.main === module) {
        main()
            .then(() => process.exit(0))
            .catch((error) => {
                console.error(`\n${error?.stack ?? error}`);
                process.exit(1);
            });
    }
}

module.exports = {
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
    verify,
    verifyContracts
};
