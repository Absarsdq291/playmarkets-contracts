const fs = require("fs");
const hardhat = require("hardhat");
const path = require("path");

const { FACET_CUT_ACTION } = require("../shared/types");

const discoverFacets = (diamondDirectory) => {
    // Getting diamond artifacts path.
    const diamondArtifactsPath = path.join(process.cwd(), "artifacts", diamondDirectory);

    // Getting facet names.
    const facetNames = [];

    const readDirectory = (directoryToRead) => {
        const entries = fs.readdirSync(directoryToRead, { withFileTypes: true });

        for (const entry of entries) {
            const fullPath = path.join(directoryToRead, entry.name);

            if (entry.isDirectory()) {
                readDirectory(fullPath);
            } else if (entry.isFile() && entry.name.endsWith(".json") && !entry.name.endsWith(".dbg.json")) {
                const contractName = entry.name.replace(".json", "");

                if (contractName.endsWith("Facet")) {
                    facetNames.push(contractName);
                }
            }
        }
    };

    readDirectory(diamondArtifactsPath);

    return facetNames;
};

const encodeInitCalldata = async (
    diamondInitName,
    diamondInitInitializer,
    diamondInitInitializerParameters,
    diamondInitInitializerParameterTypes
) => {
    // Getting diamond init factory.
    const diamondInitFactory = await hardhat.ethers.getContractFactory(diamondInitName);

    // Getting diamond init interface.
    const diamondInitInterface = diamondInitFactory.interface;

    // Encoding diamond init initializer arguments.
    const diamondInitInitializerArguments = hardhat.ethers.AbiCoder.defaultAbiCoder().encode(
        [diamondInitInitializerParameterTypes],
        [diamondInitInitializerParameters]
    );

    // Encoding diamond init calldata.
    const diamondInitCalldata = diamondInitInterface.encodeFunctionData(diamondInitInitializer, [
        diamondInitInitializerArguments
    ]);

    return diamondInitCalldata;
};

const getFacetCuts = (facetData) => {
    // Getting facet cuts for each facet.
    const facetCuts = [];

    for (const [facetName, facetAddress] of Object.entries(facetData)) {
        facetCuts.push({
            facetAddress: facetAddress,
            action: FACET_CUT_ACTION.Add,
            functionSelectors: getSelectors(facetName)
        });
    }

    return facetCuts;
};

const getSelectors = (facetName) => {
    // Getting interface from artifacts.
    const artifact = hardhat.artifacts.readArtifactSync(facetName);
    const interface = new hardhat.ethers.Interface(artifact.abi);

    // Getting all selectors.
    const selectors = [];

    interface.forEachFunction((method) => {
        selectors.push(method.selector);
    });

    return selectors;
};

const retrieveFacetCuts = async (upgradeFacetNames, upgradeFacetAddresses, oldFacetAddresses, diamondAddress) => {
    const facetCuts = [];

    // Process each facet being upgraded
    for (let i = 0; i < upgradeFacetNames.length; i++) {
        const facetName = upgradeFacetNames[i];
        const newFacetAddress = upgradeFacetAddresses[i];
        const oldFacetAddress = oldFacetAddresses[i];

        // Get selectors from artifact
        const newSelectors = getSelectors(facetName);
        const newSelectorsSet = new Set(newSelectors);

        // Check if this is a newly added facet
        const isNewFacet = !oldFacetAddress || oldFacetAddress === hardhat.ethers.ZeroAddress;

        if (isNewFacet) {
            // Adding all selectors for a new facet.
            facetCuts.push({
                facetAddress: newFacetAddress,
                action: FACET_CUT_ACTION.Add,
                functionSelectors: newSelectors
            });

            continue;
        }

        // Getting deployed selectors for this facet.
        const deployedSelectors = await retrieveSelectors(oldFacetAddress, diamondAddress);
        const deployedSelectorsSet = new Set(deployedSelectors);

        const selectorsToAdd = [];
        const selectorsToReplace = [];
        const selectorsToRemove = [];

        for (const selector of newSelectors) {
            if (deployedSelectorsSet.has(selector)) {
                // Replacing selectors that already exist in the deployed facet.
                selectorsToReplace.push(selector);
            } else {
                // Adding selectors that do not exist in the deployed facet.
                selectorsToAdd.push(selector);
            }
        }

        // Removing selectors that do not exist in the ugraded version.
        for (const selector of deployedSelectors) {
            if (!newSelectorsSet.has(selector)) {
                selectorsToRemove.push(selector);
            }
        }

        // Creating facet cut for additions.
        if (selectorsToAdd.length > 0) {
            facetCuts.push({
                facetAddress: newFacetAddress,
                action: FACET_CUT_ACTION.Add,
                functionSelectors: selectorsToAdd
            });
        }

        // Creating facet cut for replacements.
        if (selectorsToReplace.length > 0) {
            facetCuts.push({
                facetAddress: newFacetAddress,
                action: FACET_CUT_ACTION.Replace,
                functionSelectors: selectorsToReplace
            });
        }

        // Creating facet cut for removals.
        if (selectorsToRemove.length > 0) {
            facetCuts.push({
                facetAddress: hardhat.ethers.ZeroAddress,
                action: FACET_CUT_ACTION.Remove,
                functionSelectors: selectorsToRemove
            });
        }
    }

    return facetCuts;
};

const retrieveSelectors = async (oldFacetAddress, diamondAddress) => {
    // Getting diamond loupe facet instance.
    const diamondLoupeFacetInstance = await hardhat.ethers.getContractAt("DiamondLoupeFacet", diamondAddress);

    // Getting selectors.
    const selectors = await diamondLoupeFacetInstance.facetFunctionSelectors(oldFacetAddress);

    return selectors;
};

const stringifyFacetData = (facetData) => {
    const facetPairs = Object.entries(facetData).map(([name, address]) => {
        return `${name}~${address}`;
    });

    return facetPairs.join("|");
};

const unstringifyFacetData = (encodedData) => {
    if (!encodedData) {
        return {};
    }

    return Object.fromEntries(encodedData.split("|").map((pair) => pair.split("~")));
};

module.exports = {
    discoverFacets,
    encodeInitCalldata,
    getFacetCuts,
    retrieveFacetCuts,
    stringifyFacetData,
    unstringifyFacetData
};
