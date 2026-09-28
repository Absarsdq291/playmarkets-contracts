require("@nomicfoundation/hardhat-foundry");
require("@nomicfoundation/hardhat-toolbox");
require("@openzeppelin/hardhat-upgrades");
require("dotenv").config({ quiet: true });
require("hardhat-contract-sizer");
require("hardhat-storage-layout");

/**
 * @type {import("hardhat/config").HardhatUserConfig}
 */
module.exports = {
    solidity: {
        compilers: [
            {
                version: "0.8.30",
                settings: {
                    optimizer: {
                        enabled: true,
                        runs: 1000000
                    },
                    evmVersion: "cancun",
                    viaIR: true
                }
            }
        ],
        // Verifying a beacon round happens once per market, in a keeper transaction, while opens and closes
        // are the hot paths. Fewer runs keeps the contract under the 24576 byte code limit without making
        // the rest of the repo trade gas for size.
        overrides: {
            // Keeps the drand verifier under the code size limit.
            "contracts/libraries/DrandEvmnetVerifier.sol": {
                version: "0.8.30",
                settings: {
                    optimizer: {
                        enabled: true,
                        runs: 10000
                    },
                    evmVersion: "cancun",
                    viaIR: true
                }
            },
            "contracts/TerminationMarket.sol": {
                version: "0.8.30",
                settings: {
                    optimizer: {
                        enabled: true,
                        runs: 10000
                    },
                    evmVersion: "cancun",
                    viaIR: true
                }
            }
        }
    },
    networks: {
        hardhat: {
            forking: process.env.HARDHAT_FORK === "true" ? { url: process.env.URL_PRODUCTION } : undefined
        },
        production: {
            url: process.env.URL_PRODUCTION || "https://place.holder",
            accounts: [
                process.env.PRIVATE_KEY_PRODUCTION ||
                    "0x0000000000000000000000000000000000000000000000000000000000000000"
            ]
        },
        staging: {
            url: process.env.URL_STAGING || "https://place.holder",
            accounts: [
                process.env.PRIVATE_KEY_STAGING || "0x0000000000000000000000000000000000000000000000000000000000000000"
            ]
        },
        development: {
            url: process.env.URL_DEVELOPMENT || "https://place.holder",
            accounts: [
                process.env.PRIVATE_KEY_DEVELOPMENT ||
                    "0x0000000000000000000000000000000000000000000000000000000000000000"
            ]
        }
    },
    etherscan: {
        apiKey: process.env.ETHERSCAN_API_KEY
    },
    paths: {
        tests: "tests_hardhat"
    },
    gasReporter: {
        enabled: process.env.REPORT_GAS === "true",
        outputFile: "docs/gas-report.txt",
        noColors: true
    },
    contractSizer: {
        unit: "B"
    }
};
