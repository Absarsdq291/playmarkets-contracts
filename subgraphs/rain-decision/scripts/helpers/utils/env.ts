import dotenv from "dotenv";
import fs from "fs";

import { ENV_STATE } from "../shared/states";
import { Variables } from "../shared/types";

import { generateVariableKeys } from "./var";

dotenv.config({ quiet: true });

function getEnv(baseKey: string, filePath: string = ".env"): string {
    // Configuring env if required.
    if (filePath !== ".env") {
        dotenv.config({ path: filePath, quiet: true, override: true });
    }

    // Getting possible variable keys.
    const variableKeys = generateVariableKeys(baseKey);

    // Getting valid variable.
    for (const variableKey of variableKeys) {
        const variable = process.env[variableKey];

        if (variable) {
            return variable;
        }
    }

    // Throwing error if no valid variable was found.
    throw new Error("Env variable not found");
}

function updateEnv(key: string, value: string, filePath?: string): void;
function updateEnv(variables: Variables, filePath?: string): void;
function updateEnv(...args: [string, string, string?] | [Variables, string?]): void {
    let baseVariables: Variables = {};
    let filePathIndex: number;

    // Parsing arguments.
    const [firstArgument] = args;

    if (typeof firstArgument === "string") {
        // Processing for a key-value pair, if the first parameter is a string.
        baseVariables[firstArgument] = args[1] as string;

        filePathIndex = 2;
    } else if (firstArgument && typeof firstArgument === "object") {
        // Using directly, if the first parameter is an object.
        baseVariables = firstArgument;

        filePathIndex = 1;
    } else {
        // Throwing error conditionally.
        throw new Error("Invalid arguments");
    }

    const filePath = (args[filePathIndex] as string | undefined) || ".env";

    // Loading env if not previously saved to shared state.
    if (!ENV_STATE[filePath]) {
        // Getting env.
        const env = fs.readFileSync(filePath, "utf8");

        // Saving env to shared state.
        ENV_STATE[filePath] = env;
    }

    // Getting variable key for each base key.
    const variables: Variables = {};

    for (const [baseKey, value] of Object.entries(baseVariables)) {
        // Getting possible variable keys.
        const variableKeys = generateVariableKeys(baseKey);

        // Getting valid variable key.
        let variableKey = variableKeys.find((key) => ENV_STATE[filePath].includes(`${key}=`));

        // Falling back to default variable key if no valid variable key found.
        if (!variableKey) {
            variableKey = variableKeys[0];
        }

        // Saving value to the variable key.
        variables[variableKey] = value;
    }

    // Parsing env.
    const lines = ENV_STATE[filePath].split("\n");
    const keys = Object.keys(variables);
    const allKeys = new Set<string>();

    // Updating environment variables where applicable.
    let env = "";

    for (let i = 0; i < lines.length; i++) {
        const line = lines[i];
        const trimmedLine = line.trim();

        if (trimmedLine && !trimmedLine.startsWith("#") && trimmedLine.includes("=")) {
            const [currentKey] = trimmedLine.split("=");

            if (keys.includes(currentKey)) {
                env += `${currentKey}=${variables[currentKey]}`;

                allKeys.add(currentKey);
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

    // Adding a trailing Newline if missing.
    if (!env.endsWith("\n")) {
        env += "\n";
    }

    // Adding new environment variables where applicable.
    keys.forEach((key) => {
        if (!allKeys.has(key)) {
            env += "\n";
            env += `${key}=${variables[key]}`;

            if (key === keys[keys.length - 1]) {
                env += "\n";
            }
        }
    });

    // Saving env to shared state.
    ENV_STATE[filePath] = env;

    // Saving env to file.
    fs.writeFileSync(filePath, env);
}

export { getEnv, updateEnv };
