import { CommandType, Arguments } from "./types";

const ARG_STATE: Arguments = {
    project: "",
    commandType: CommandType.NONE,
    provider: "studio",
    network: "arbitrum",
    environment: "development"
};

const ENV_STATE: Record<string, string> = {};

export { ARG_STATE, ENV_STATE };
