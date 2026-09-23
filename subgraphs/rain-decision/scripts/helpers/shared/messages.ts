const HELP_MESSAGE = `
Usage: yarn deploy [provider] [network] <environment>

Arguments:
  provider      Subgraph provider (studio, goldsky)
                [optional, default: goldsky]
  network       Target network (arbitrum, base, bsc, mainnet, polygon, sepolia)
                [optional, ignored if only 1 network is configured]
  environment   Deployment environment (production, staging, development)

Examples:
  yarn deploy production
  yarn deploy studio production
  yarn deploy arbitrum production
  yarn deploy studio arbitrum production

Options:
  --help, -h    Show this help message
`;

const HELP_MESSAGE_MINIMAL = `
Usage: yarn <command> [network] <environment>

Arguments:
  command       Execution command (build, codegen, codegen-build, prepare)
  network       Target network (arbitrum, base, bsc, mainnet, polygon, sepolia)
                [optional, ignored if only 1 network is configured]
  environment   Deployment environment (production, staging, development)

Examples:
  yarn build production
  yarn build arbitrum production

Options:
  --help, -h    Show this help message
`;

export { HELP_MESSAGE, HELP_MESSAGE_MINIMAL };
