import { Environment, Network, Provider } from "./types";

const DEFAULT_PROVIDER: Provider = "goldsky";

const ENVIRONMENTS: Environment[] = ["development", "staging", "production"];
const NETWORKS: Network[] = ["arbitrum", "base", "bsc", "mainnet", "polygon", "sepolia"];
const PROVIDERS: Provider[] = ["studio", "goldsky"];

export { DEFAULT_PROVIDER, ENVIRONMENTS, NETWORKS, PROVIDERS };
