import fs from "fs";
import path from "path";

function findNetwork(): string {
    // Getting networks directory path.
    const networksPath = path.join(process.cwd(), "networks");

    // Getting all directories in networks other than example.
    const networks = fs
        .readdirSync(networksPath, { withFileTypes: true })
        .filter((dirent) => dirent.isDirectory())
        .map((dirent) => dirent.name)
        .filter((name) => name !== "example");

    // Throwing error if no configured network is found.
    if (networks.length === 0) {
        throw new Error("No configured network found");
    }

    // Throwing error if multiple configured networks are found.
    if (networks.length > 1) {
        throw new Error(`Multiple configured networks found: ${networks.join(", ")}`);
    }

    // Getting valid network.
    const network = networks[0];

    return network;
}

export { findNetwork };
