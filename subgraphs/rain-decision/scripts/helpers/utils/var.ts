import { ARG_STATE } from "../shared/states";
import { Increment } from "../shared/types";

function generateVariableKeys(baseKey: string): string[] {
    // Getting variable key suffixes.
    const provider = ARG_STATE.provider.toUpperCase();
    const network = ARG_STATE.network.toUpperCase();
    const environment = ARG_STATE.environment.toUpperCase();

    return [
        `${baseKey}_${provider}_${network}_${environment}`,
        `${baseKey}_${provider}_${network}`,
        `${baseKey}_${provider}`,
        baseKey
    ];
}

function incrementVersion(version: string, increment: Increment = "patch"): string {
    // Getting clean version.
    const cleanVersion = version.startsWith("v") ? version.slice(1) : version;

    // Splitting version.
    let [major, minor, patch] = cleanVersion.split(".").map(Number);

    // Incrementing version.
    switch (increment) {
        case "major":
            major += 1;
            minor = 0;
            patch = 0;
            break;
        case "minor":
            minor += 1;
            patch = 0;
            break;
        case "patch":
        default:
            patch += 1;
            break;
    }

    return `v${major}.${minor}.${patch}`;
}

function replaceVariables(template: string, variables: Record<string, string>): string {
    // Replacing all applicable variables from the record in the template.
    return Object.entries(variables).reduce((str, [key, value]) => str.replace(key, value), template);
}

export { generateVariableKeys, incrementVersion, replaceVariables };
