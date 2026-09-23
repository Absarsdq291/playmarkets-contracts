// Environment variable resolution for the deployment scripts, and the writing back of deployed addresses.
//
// Every initializer argument is resolved through a list of variable names, ordered from the most specific to the most
// generic, e.g. `CONDUIT_INITIAL_OWNER_ADDRESS` then `INITIAL_OWNER_ADDRESS`. The first name that holds a non-empty
// value wins, which allows a single generic value to drive the whole deployment while still permitting per contract
// overrides. See `.env.example` for the full list of supported names.
//
// Every name is looked up with the suffix of the environment being deployed to before the unsuffixed one, e.g.
// `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2` then `PLINKO_MARKET_ADDRESS`. That keeps the deployment addresses of the
// environments side by side in a single `.env`, while shared values such as `SIGNER_ADDRESS` stay written once.

require("dotenv").config({ quiet: true });

const fs = require("fs");

const { AbiCoder, getAddress, isAddress, isHexString } = require("ethers");

// Every known deployment environment, i.e. the accepted values of `BRANCH_ENVIRONMENT`.
const ENVIRONMENTS = ["production", "staging", "development-v1", "development-v2"];

// Environment this branch deploys to, i.e. the single line to change on a branch for another environment.
// `DEPLOYMENT_ENVIRONMENT` overrides it for a one off run without touching the file.
//
// It is a branch constant rather than the hardhat network name, since the same network entry, i.e. the same rpc url
// and chain, serves more than one environment.
const BRANCH_ENVIRONMENT = "development-v2";

// Route types as declared by `IConduit.RouteType`.
const ROUTE_TYPES = { UNISWAP_V2: 0, UNISWAP_V3: 1 };

// Aliases accepted for route types in the environment.
const ROUTE_TYPE_ALIASES = {
    0: 0,
    1: 1,
    v2: 0,
    v3: 1,
    uniswap_v2: 0,
    uniswap_v3: 1,
    uniswapv2: 0,
    uniswapv3: 1
};

// Contents of every file written by `updateEnv`, so a second call in the same run rewrites what the first left.
const ENV_STATE = {};

// Environment being deployed to, e.g. `development-v2`.
function deploymentEnvironment() {
    const override = process.env.DEPLOYMENT_ENVIRONMENT;
    const value = override !== undefined && String(override).trim() !== "" ? String(override) : BRANCH_ENVIRONMENT;
    const environment = value.trim().toLowerCase();

    if (!ENVIRONMENTS.includes(environment)) {
        throw new Error(
            `Unknown deployment environment "${environment}". Valid values are: ${ENVIRONMENTS.join(", ")}. ` +
                `Set it in scripts/utils/env.js, or add the new environment to ENVIRONMENTS.`
        );
    }

    return environment;
}

// Suffix appended to every variable name, e.g. `DEVELOPMENT_V2`.
function environmentSuffix() {
    return deploymentEnvironment()
        .toUpperCase()
        .replace(/[^A-Z0-9]+/g, "_");
}

// Name suffixed with the environment, e.g. `PLINKO_MARKET_ADDRESS_DEVELOPMENT_V2`.
function scopedName(name) {
    return `${name}_${environmentSuffix()}`;
}

// The given names, each preceded by its environment scoped variant, so a value set for the environment wins over the
// shared one, e.g. `FEE_BPS_DEVELOPMENT_V2` then `FEE_BPS`.
function scopedNames(names) {
    const suffix = environmentSuffix();

    return [].concat(names).flatMap((name) => [`${name}_${suffix}`, name]);
}

// Resolves the first name that holds a non-empty value, or undefined when none is set.
function resolve(names) {
    for (const name of scopedNames(names)) {
        const value = process.env[name];

        if (value !== undefined && String(value).trim() !== "") {
            return { name, value: String(value).trim() };
        }
    }

    return undefined;
}

// Throws with the list of names that can satisfy the value.
function missing(names, label) {
    const list = [].concat(names).join(" or ");

    throw new Error(`Missing environment variable for ${label}. Set one of: ${list}`);
}

function requiredAddress(names, label) {
    const entry = resolve(names);

    if (!entry) {
        missing(names, label);
    }

    if (!isAddress(entry.value)) {
        throw new Error(`${entry.name} is not a valid address: "${entry.value}" (${label})`);
    }

    return getAddress(entry.value);
}

function optionalAddress(names) {
    const entry = resolve(names);

    if (!entry) {
        return undefined;
    }

    if (!isAddress(entry.value)) {
        throw new Error(`${entry.name} is not a valid address: "${entry.value}"`);
    }

    return getAddress(entry.value);
}

function requiredUint(names, label, bounds = {}) {
    const entry = resolve(names);

    if (!entry) {
        missing(names, label);
    }

    return parseUint(entry, label, bounds);
}

function optionalUint(names, label, bounds = {}) {
    const entry = resolve(names);

    return entry ? parseUint(entry, label, bounds) : undefined;
}

function parseUint(entry, label, bounds) {
    const normalized = entry.value.replace(/[_,\s]/g, "");

    if (!/^(0x[0-9a-fA-F]+|\d+)$/.test(normalized)) {
        throw new Error(`${entry.name} is not a valid unsigned integer: "${entry.value}" (${label})`);
    }

    const parsed = BigInt(normalized);

    if (bounds.min !== undefined && parsed < bounds.min) {
        throw new Error(`${entry.name} must be at least ${bounds.min}, got ${parsed} (${label})`);
    }

    if (bounds.max !== undefined && parsed > bounds.max) {
        throw new Error(`${entry.name} must be at most ${bounds.max}, got ${parsed} (${label})`);
    }

    return parsed;
}

function flag(names, fallback) {
    const entry = resolve(names);

    if (!entry) {
        return fallback;
    }

    const value = entry.value.toLowerCase();

    if (["true", "1", "yes", "y"].includes(value)) {
        return true;
    }

    if (["false", "0", "no", "n"].includes(value)) {
        return false;
    }

    throw new Error(`${entry.name} is not a valid boolean: "${entry.value}"`);
}

// Lower cased, comma separated entries, where "none" is an explicitly empty list.
function list(names, fallback) {
    const entry = resolve(names);

    if (!entry) {
        return fallback;
    }

    if (entry.value.toLowerCase() === "none") {
        return [];
    }

    return entry.value
        .split(",")
        .map((item) => item.trim().toLowerCase())
        .filter((item) => item !== "");
}

// Resolves an `IEntryPoint.FeeBps` struct from a comma separated triple, i.e. `conduit,reservoir,payoff`.
function requiredFeeBps(names, label) {
    const entry = resolve(names);

    if (!entry) {
        missing(names, label);
    }

    const parts = entry.value.split(",").map((part) => part.trim());

    if (parts.length !== 3) {
        throw new Error(
            `${entry.name} must be three comma separated values, i.e. "conduitFeeBps,reservoirFeeBps,payoffFeeBps", ` +
                `got "${entry.value}" (${label})`
        );
    }

    const [conduitFeeBps, reservoirFeeBps, payoffFeeBps] = parts.map((part, index) =>
        parseUint({ name: `${entry.name}[${index}]`, value: part }, label, { max: 500n })
    );

    const total = conduitFeeBps + reservoirFeeBps + payoffFeeBps;

    // Mirrors `_MAX_TOTAL_FEE_BPS` in the entry point.
    if (total > 500n) {
        throw new Error(`${entry.name} totals ${total} bps which exceeds the maximum of 500 bps (${label})`);
    }

    return [conduitFeeBps, reservoirFeeBps, payoffFeeBps];
}

// Resolves an `IConduit.Route` struct, or undefined when no path is set.
//
// A path given as a `0x` prefixed hex string is forwarded verbatim, which is the only accepted form for uniswap v3
// since the router expects a packed `token,fee,token,...` path. A comma separated list of addresses is abi encoded as
// `address[]`, which is what the conduit decodes for uniswap v2 routes.
function optionalRoute(typeNames, pathNames, label) {
    const pathEntry = resolve(pathNames);

    if (!pathEntry) {
        return undefined;
    }

    const typeEntry = resolve(typeNames);
    const isPacked = isHexString(pathEntry.value);

    // The shape of the path already determines the route type, so it only has to be set explicitly to disambiguate
    // a path that is abi encoded by hand. A packed hex path is what uniswap v3 expects, while a comma separated
    // token list is only meaningful for uniswap v2.
    const routeType =
        typeEntry === undefined
            ? isPacked
                ? ROUTE_TYPES.UNISWAP_V3
                : ROUTE_TYPES.UNISWAP_V2
            : parseRouteType(typeEntry);

    if (isPacked) {
        return { routeType, path: pathEntry.value };
    }

    const tokens = pathEntry.value.split(",").map((token) => token.trim());

    if (routeType === ROUTE_TYPES.UNISWAP_V3) {
        throw new Error(
            `${pathEntry.name} must be a packed hex path for a uniswap v3 route, i.e. ` +
                `"0x<tokenIn><fee><tokenOut>" (${label})`
        );
    }

    if (tokens.length < 2 || tokens.some((token) => !isAddress(token))) {
        throw new Error(
            `${pathEntry.name} must be at least two comma separated token addresses for a uniswap v2 route, ` +
                `got "${pathEntry.value}" (${label})`
        );
    }

    return {
        routeType,
        path: AbiCoder.defaultAbiCoder().encode(["address[]"], [tokens.map((token) => getAddress(token))])
    };
}

function parseRouteType(entry) {
    const key = entry.value.toLowerCase().replace(/[\s-]/g, "");
    const routeType = ROUTE_TYPE_ALIASES[key];

    if (routeType === undefined) {
        throw new Error(
            `${entry.name} is not a valid route type: "${entry.value}". ` + `Use 0 or UNISWAP_V2, or 1 or UNISWAP_V3`
        );
    }

    return routeType;
}

// Writes variables into `.env`, or into the given file. An existing line is rewritten in place and a new variable is
// appended, so the file keeps its layout and comments. Accepts either a key and a value, or an object of both.
function updateEnv(...args) {
    let variables = {};
    let filePathIndex;

    // Parsing arguments.
    const [firstArgument] = args;

    if (typeof firstArgument === "string") {
        variables[firstArgument] = args[1];
        filePathIndex = 2;
    } else if (firstArgument && typeof firstArgument === "object") {
        variables = firstArgument;
        filePathIndex = 1;
    } else {
        throw new Error("Invalid arguments");
    }

    const filePath = args[filePathIndex] || ".env";

    // Loading the file if not previously saved to shared state.
    if (!ENV_STATE[filePath]) {
        ENV_STATE[filePath] = fs.readFileSync(filePath, "utf8");
    }

    const lines = ENV_STATE[filePath].split("\n");
    const keys = Object.keys(variables);
    const written = new Set();

    // Rewriting the variables that are already present.
    let env = "";

    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        const trimmedLine = line.trim();

        if (trimmedLine && !trimmedLine.startsWith("#") && trimmedLine.includes("=")) {
            const [currentKey] = trimmedLine.split("=");

            if (keys.includes(currentKey)) {
                env += `${currentKey}=${variables[currentKey]}`;

                written.add(currentKey);
            } else {
                env += line;
            }
        } else {
            env += line;
        }

        if (i < lines.length - 1) {
            env += "\n";
        }
    }

    // Adding a trailing newline if missing.
    if (!env.endsWith("\n")) {
        env += "\n";
    }

    // Appending the variables that are not present yet.
    keys.forEach((key) => {
        if (!written.has(key)) {
            env += "\n";
            env += `${key}=${variables[key]}`;

            if (key === keys[keys.length - 1]) {
                env += "\n";
            }
        }
    });

    ENV_STATE[filePath] = env;

    fs.writeFileSync(filePath, env);
}

module.exports = {
    BRANCH_ENVIRONMENT,
    ENVIRONMENTS,
    ROUTE_TYPES,
    deploymentEnvironment,
    environmentSuffix,
    flag,
    list,
    optionalAddress,
    optionalRoute,
    optionalUint,
    requiredAddress,
    requiredFeeBps,
    requiredUint,
    resolve,
    scopedName,
    scopedNames,
    updateEnv
};
