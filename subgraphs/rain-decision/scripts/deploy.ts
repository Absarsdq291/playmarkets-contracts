import { configure } from "./helpers/config/config";
import { getEnv, updateEnv } from "./helpers/utils/env";
import { getCommands, executeCommands } from "./helpers/utils/exec";
import { incrementVersion } from "./helpers/utils/var";

function deploy() {
    // Configuring.
    configure();

    // Deployment variables.
    const version = getEnv("SUBGRAPH_VERSION");

    // Getting commands.
    const commands = getCommands(version);

    // Executing commands.
    executeCommands(commands);

    // Preparing update values.
    const incrementedVersion = incrementVersion(version);

    // Updating env.
    updateEnv("SUBGRAPH_VERSION", incrementedVersion);

    // Exiting.
    process.exit();
}

deploy();
