const enum CommandType {
    NONE = "none",
    BUILD = "build",
    CODEGEN = "codegen",
    CODEGEN_BUILD = "codegen-build",
    PREPARE = "prepare"
}

type Arguments = {
    project: string;
    commandType: CommandType;
    provider: Provider;
    network: Network;
    environment: Environment;
};

type Environment = "development" | "staging" | "production";
type Increment = "major" | "minor" | "patch";
type Network = "arbitrum" | "base" | "bsc" | "mainnet" | "polygon" | "sepolia";
type Provider = "studio" | "goldsky";

type Variables = Record<string, string>;

export { CommandType, Arguments, Environment, Increment, Network, Provider, Variables };
