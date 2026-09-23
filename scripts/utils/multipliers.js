// Reads and validates the plinko multiplier tables from `docs/Multipliers.json`.
//
// Kept free of hardhat and of the environment so both `setup-multipliers.js` and the deployment script can build
// the same payloads. Everything here is pure, i.e. it never touches the chain.

const fs = require("fs");
const path = require("path");

// Must match `PlinkoMarket._BUCKET_SCALE`.
const BUCKET_SCALE = 10n ** 18n;

// Must match the bounds enforced by `PlinkoMarket.setAllMultipliers`.
const MIN_RISK = 1;
const MAX_RISK = 3;
const MIN_ROWS = 8;
const MAX_ROWS = 16;

// Rows seeded per transaction. Every bucket costs three cold storage slots, so the full 117 buckets of a
// risk tier do not comfortably fit in one transaction. Override with `ROWS_PER_TX`.
const DEFAULT_ROWS_PER_TX = 4;

const MULTIPLIERS_FILE = path.join(__dirname, "..", "..", "docs", "Multipliers.json");

// Reads the multiplier tables, parsing every numeric literal as a string first.
// Limits and multipliers are 1e18-scaled and exceed `Number.MAX_SAFE_INTEGER`, so a plain
// `JSON.parse` would silently round them. Quoting the literals keeps the values exact for `BigInt`.
const loadMultipliers = () => {
    // Reading the raw file.
    const rawMultipliers = fs.readFileSync(MULTIPLIERS_FILE, "utf8");

    // Quoting numeric literals to preserve precision.
    const quotedMultipliers = rawMultipliers.replace(/:\s*(-?\d+)(?=\s*[,}\]\s])/g, ': "$1"');

    return JSON.parse(quotedMultipliers);
};

// Converts one raw table into the `Multiplier[]` tuples expected by the contract.
const buildTable = (rawTable, risk, rows) => {
    const table = rawTable.map((bucket) => ({
        lowerLimit: BigInt(bucket.lowerLimit),
        upperLimit: BigInt(bucket.upperLimit),
        multiplier: BigInt(bucket.multiplier)
    }));

    // Validating the table locally so a malformed entry fails before any gas is spent.
    if (table.length === 0) {
        throw new Error(`Error: empty multiplier table for risk ${risk}, rows ${rows}`);
    }

    for (let index = 0; index < table.length; index++) {
        const bucket = table[index];

        // Enforcing the same contiguous, gapless CDF the contract requires.
        const expectedLowerLimit = index === 0 ? 0n : table[index - 1].upperLimit + 1n;

        if (bucket.lowerLimit !== expectedLowerLimit) {
            throw new Error(
                `Error: risk ${risk}, rows ${rows}, bucket ${index} starts at ${bucket.lowerLimit}, ` +
                    `expected ${expectedLowerLimit}`
            );
        }

        if (bucket.upperLimit < bucket.lowerLimit) {
            throw new Error(`Error: risk ${risk}, rows ${rows}, bucket ${index} has an inverted range`);
        }
    }

    // Enforcing full coverage of the roll domain.
    const lastUpperLimit = table[table.length - 1].upperLimit;

    if (lastUpperLimit !== BUCKET_SCALE - 1n) {
        throw new Error(`Error: risk ${risk}, rows ${rows} ends at ${lastUpperLimit}, expected ${BUCKET_SCALE - 1n}`);
    }

    return table;
};

// Groups the file contents into one validated payload per risk tier.
const buildPayloads = (multipliers, riskFilter, rowsFilter) => {
    const payloads = [];
    const skipped = [];

    for (const rawRisk of Object.keys(multipliers).sort((a, b) => Number(a) - Number(b))) {
        const risk = Number(rawRisk);

        if (risk < MIN_RISK || risk > MAX_RISK) {
            throw new Error(`Error: risk ${risk} is out of the supported range [${MIN_RISK}-${MAX_RISK}]`);
        }

        if (riskFilter.length > 0 && !riskFilter.includes(risk)) {
            continue;
        }

        const rowCounts = [];
        const multipliersList = [];

        for (const rawRows of Object.keys(multipliers[rawRisk]).sort((a, b) => Number(a) - Number(b))) {
            const rows = Number(rawRows);

            // The file still carries retired row counts for some risks; the contract rejects them, so they
            // are skipped rather than sent on-chain to fail the whole batch.
            if (rows < MIN_ROWS || rows > MAX_ROWS) {
                skipped.push(`risk ${risk} rows ${rows}`);

                continue;
            }

            if (rowsFilter.length > 0 && !rowsFilter.includes(rows)) {
                continue;
            }

            rowCounts.push(rows);
            multipliersList.push(buildTable(multipliers[rawRisk][rawRows], risk, rows));
        }

        if (rowCounts.length === 0) {
            continue;
        }

        payloads.push({ risk: risk, rowCounts: rowCounts, multipliersList: multipliersList });
    }

    if (payloads.length === 0) {
        throw new Error("Error: no multiplier tables matched the requested risks and rows");
    }

    if (skipped.length > 0) {
        console.log(`Skipping unsupported tables: ${skipped.join(", ")}`);
    }

    return payloads;
};

// Splits a risk payload into batches of at most `rowsPerTx` row counts.
const batchPayload = ({ rowCounts, multipliersList }, rowsPerTx) => {
    const batches = [];

    for (let index = 0; index < rowCounts.length; index += rowsPerTx) {
        batches.push({
            rowCounts: rowCounts.slice(index, index + rowsPerTx),
            multipliersList: multipliersList.slice(index, index + rowsPerTx)
        });
    }

    return batches;
};

// Resolves the risk and row filters from the environment, i.e. `RISKS` and `ROWS`.
const resolveFilters = () => {
    const parse = (value) =>
        (value || "")
            .split(",")
            .map((item) => Number(item.trim()))
            .filter((item) => !Number.isNaN(item) && item !== 0);

    const rowsFilter = parse(process.env.ROWS);

    for (const rows of rowsFilter) {
        if (rows < MIN_ROWS || rows > MAX_ROWS) {
            throw new Error(`Error: rows ${rows} is out of the supported range [${MIN_ROWS}-${MAX_ROWS}]`);
        }
    }

    return { riskFilter: parse(process.env.RISKS), rowsFilter };
};

// Resolves the rows seeded per transaction from `ROWS_PER_TX`.
const resolveRowsPerTx = () => {
    const rowsPerTx = Number(process.env.ROWS_PER_TX || DEFAULT_ROWS_PER_TX);

    if (!Number.isInteger(rowsPerTx) || rowsPerTx < 1) {
        throw new Error("Error: invalid `ROWS_PER_TX`");
    }

    return rowsPerTx;
};

module.exports = {
    BUCKET_SCALE,
    DEFAULT_ROWS_PER_TX,
    MAX_RISK,
    MAX_ROWS,
    MIN_RISK,
    MIN_ROWS,
    MULTIPLIERS_FILE,
    batchPayload,
    buildPayloads,
    buildTable,
    loadMultipliers,
    resolveFilters,
    resolveRowsPerTx
};
