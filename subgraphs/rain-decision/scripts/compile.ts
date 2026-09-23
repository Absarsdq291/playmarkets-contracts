import { configure } from "./helpers/config/config";
import { getCommands, executeCommands } from "./helpers/utils/exec";

function compile() {
    // Configuring.
    const minimal = true;
    configure(minimal);

    // Getting commands.
    const commands = getCommands();

    // Executing commands.
    executeCommands(commands);

    // Exiting.
    process.exit();
}

compile();
