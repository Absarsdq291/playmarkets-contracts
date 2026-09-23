import { DEFAULT_PROVIDER, ENVIRONMENTS, NETWORKS, PROVIDERS } from "../shared/constants";
import { HELP_MESSAGE, HELP_MESSAGE_MINIMAL } from "../shared/messages";
import { ARG_STATE } from "../shared/states";
import { CommandType, Environment, Network, Provider } from "../shared/types";
import { findNetwork } from "../utils/find";

function configure(minimal: boolean = false) {
    // Getting command line arguments.
    const args = process.argv;

    if (minimal) {
        // Handling minimal help message.
        handleHelpMinimal(args);

        // Loading command type to shared state.
        loadCommandType(args);

        // Loading network to shared state.
        loadNetworkMinimal(args);
    } else {
        // Handling help message.
        handleHelp(args);

        // Loading project to shared state.
        loadProject(args);

        // Loading provider to shared state.
        loadProvider(args);

        // Loading network to shared state.
        loadNetwork(args);
    }

    // Loading environment to shared state.
    loadEnvironment(args);
}

function handleHelp(args: string[]) {
    if (args.length < 4 || args.length > 6 || args.includes("--help") || args.includes("-h")) {
        // Logging help message.
        console.log(HELP_MESSAGE);

        // Exiting conditionally.
        process.exit();
    }
}

function handleHelpMinimal(args: string[]) {
    if (args.length < 4 || args.length > 5 || args.includes("--help") || args.includes("-h")) {
        // Logging minimal help message.
        console.log(HELP_MESSAGE_MINIMAL);

        // Exiting conditionally.
        process.exit();
    }
}

function loadCommandType(args: string[]) {
    // Getting command type from command line arguments.
    const commandType = args[2];

    ARG_STATE.commandType = commandType as CommandType;
}

function loadEnvironment(args: string[]) {
    // Getting candidate environment from command line arguments.
    const candidate = args[args.length - 1];

    // Validating candidate environment.
    let environment;

    if (ENVIRONMENTS.includes(candidate as Environment)) {
        environment = candidate;
    } else {
        throw new Error("Invalid environment argument");
    }

    ARG_STATE.environment = environment as Environment;
}

function loadNetwork(args: string[]) {
    // Getting candidate network from command line arguments.
    let candidate;

    if (args.length === 6) {
        candidate = args[4];
    } else if (args.length === 5) {
        candidate = args[3];
    }

    // Validating candidate network.
    const network = NETWORKS.includes(candidate as Network) ? candidate : findNetwork();

    ARG_STATE.network = network as Network;
}

function loadNetworkMinimal(args: string[]) {
    // Getting candidate network from command line arguments.
    let candidate;

    if (args.length === 5) {
        candidate = args[3];
    }

    // Validating candidate network.
    const network = NETWORKS.includes(candidate as Network) ? candidate : findNetwork();

    ARG_STATE.network = network as Network;
}

function loadProject(args: string[]) {
    // Getting project from command line arguments.
    const project = args[2];

    // `%npm_package_name%` only expands on windows, where the npm script runs through cmd. Every other shell passes
    // it through verbatim, so the package name is read from the environment npm already provides instead.
    const isUnexpanded = project === undefined || /^[%$]/.test(project);

    ARG_STATE.project = isUnexpanded ? (process.env.npm_package_name ?? project) : project;
}

function loadProvider(args: string[]) {
    // Getting candidate provider from command line arguments.
    const candidate = args[3];

    // Validating candidate provider.
    const provider = PROVIDERS.includes(candidate as Provider) ? candidate : DEFAULT_PROVIDER;

    ARG_STATE.provider = provider as Provider;
}

export { configure };
