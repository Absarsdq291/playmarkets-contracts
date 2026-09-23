const BUILD_COMMAND = "graph build";

const CODEGEN_COMMAND = "graph codegen";

const DEPLOY_COMMANDS = {
    goldsky: "goldsky subgraph deploy $project/$version --path . --tag $environment",
    studio: "graph deploy --node https://api.studio.thegraph.com/deploy/ --version-label $version $project-$environment"
};

const PREPARE_COMMAND = "mustache networks/$network/$environment.json subgraph.template.yaml > subgraph.yaml";

export { BUILD_COMMAND, CODEGEN_COMMAND, DEPLOY_COMMANDS, PREPARE_COMMAND };
