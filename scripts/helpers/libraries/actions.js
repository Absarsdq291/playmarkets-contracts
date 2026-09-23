/**
 * @type {import("hardhat/types").HardhatRuntimeEnvironment & import("@openzeppelin/hardhat-upgrades").HardhatUpgrades}
 */
const hardhat = require("hardhat");

const { waitNextBlock } = require("../utils/blocks");

const deployContractAction = async (contractName, constructorArguments, contractOptions) => {
    // Deploying proxy.
    const contract = await hardhat.ethers.deployContract(contractName, constructorArguments, contractOptions);
    await contract.waitForDeployment();

    // Getting contract deployment variables.
    const contractAddress = contract.target;
    const deploymentTransactionHash = contract.deploymentTransaction().hash;
    const deploymentTransaction = await hardhat.ethers.provider.getTransactionReceipt(deploymentTransactionHash);
    const deploymentBlockNumber = deploymentTransaction.blockNumber;

    // Logging contract deployment variables.
    console.log(contractName, "deployed to:", contractAddress);
    console.log("at block number:", deploymentBlockNumber);

    return contractAddress;
};

const deployProxyAction = async (contractName, initializerArguments, proxyOptions, factoryOptions) => {
    // Getting contract factory.
    const contractFactory = await hardhat.ethers.getContractFactory(contractName, factoryOptions);

    // Deploying proxy.
    const proxy = await hardhat.upgrades.deployProxy(contractFactory, initializerArguments, proxyOptions);
    await proxy.waitForDeployment();

    // Getting proxy deployment variables.
    const proxyAddress = proxy.target;
    const deploymentTransactionHash = proxy.deploymentTransaction().hash;
    const deploymentTransaction = await hardhat.ethers.provider.getTransactionReceipt(deploymentTransactionHash);
    const deploymentBlockNumber = deploymentTransaction.blockNumber;
    const proxyAdminAddress = await hardhat.upgrades.erc1967.getAdminAddress(proxyAddress);
    const implementationAddress = await hardhat.upgrades.erc1967.getImplementationAddress(proxyAddress);

    // Logging proxy deployment variables.
    console.log(contractName, "proxy deployed to:", proxyAddress);
    console.log("at block number:", deploymentBlockNumber);
    if (proxyAdminAddress !== "0x" + "0".repeat(40)) console.log("admin:", proxyAdminAddress);
    console.log("implementation:", implementationAddress);

    return {
        proxyAddress: proxyAddress,
        proxyAdminAddress: proxyAdminAddress,
        implementationAddress: implementationAddress
    };
};

const upgradeProxyAction = async (contractName, proxyAddress, upgradeOptions, factoryOptions) => {
    // Getting old implementation address.
    const oldImplementationAddress = await hardhat.upgrades.erc1967.getImplementationAddress(proxyAddress);

    // Getting contract factory.
    const contractFactory = await hardhat.ethers.getContractFactory(contractName, factoryOptions);

    // Upgrading proxy.
    await hardhat.upgrades.upgradeProxy(proxyAddress, contractFactory, upgradeOptions);

    // Getting proxy upgrade variables.
    let implementationAddress;

    do {
        // Waiting for next block.
        await waitNextBlock();

        // Getting implementation address.
        implementationAddress = await hardhat.upgrades.erc1967.getImplementationAddress(proxyAddress);
    } while (implementationAddress === oldImplementationAddress);

    // Logging proxy upgrade variables.
    console.log(contractName, "proxy upgraded at:", proxyAddress);
    console.log("implementation:", implementationAddress);

    return implementationAddress;
};

module.exports = {
    deployContractAction,
    deployProxyAction,
    upgradeProxyAction
};
