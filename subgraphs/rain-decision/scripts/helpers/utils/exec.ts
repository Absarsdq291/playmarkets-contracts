import { execSync } from "child_process";

import { BUILD_COMMAND, CODEGEN_COMMAND, DEPLOY_COMMANDS, PREPARE_COMMAND } from "../shared/commands";
import { ARG_STATE } from "../shared/states";
import { CommandType } from "../shared/types";

import { replaceVariables } from "./var";

function executeCommands(commands: string[]) {
    // Executing commands.
    for (const command of commands) {
        execSync(command, { stdio: "inherit" });
    }
}

function getCommands(version: string): string[];
function getCommands(): string[];
function getCommands(input: string | void): string[] {
    // Creating a record for replacement variables.
    const variables: Record<string, string> = {
        $network: ARG_STATE.network,
        $environment: ARG_STATE.environment
    };

    // Building commands.
    const prepareCommand = replaceVariables(PREPARE_COMMAND, variables);
    const codegenCommand = CODEGEN_COMMAND;
    const buildCommand = BUILD_COMMAND;

    // Separating commands based on input.
    if (typeof input === "string") {
        // Adding variables to the record.
        variables["$project"] = ARG_STATE.project;
        variables["$version"] = input;

        // Building commands.
        const deployCommand = replaceVariables(DEPLOY_COMMANDS[ARG_STATE.provider], variables);

        return [prepareCommand, codegenCommand, buildCommand, deployCommand];
    } else {
        if (ARG_STATE.commandType === CommandType.BUILD) {
            return [prepareCommand, buildCommand];
        } else if (ARG_STATE.commandType === CommandType.CODEGEN) {
            return [prepareCommand, codegenCommand];
        } else if (ARG_STATE.commandType === CommandType.CODEGEN_BUILD) {
            return [prepareCommand, codegenCommand, buildCommand];
        } else if (ARG_STATE.commandType === CommandType.PREPARE) {
            return [prepareCommand];
        } else {
            throw new Error("Invalid command type");
        }
    }
}

export { executeCommands, getCommands };
