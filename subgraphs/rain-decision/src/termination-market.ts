import {
    ClosePositionTermination as ClosePositionTerminationEvent,
    FinalizeMarketTermination as FinalizeMarketTerminationEvent,
    InitializeMarketTermination as InitializeMarketTerminationEvent,
    OpenPositionTermination as OpenPositionTerminationEvent,
    StartMarketTermination as StartMarketTerminationEvent
} from "../generated/TerminationMarket/TerminationMarket";
import {
    ClosePositionTermination,
    FinalizeMarketTermination,
    InitializeMarketTermination,
    OpenPositionTermination,
    StartMarketTermination
} from "../generated/schema";

export function handleClosePositionTermination(event: ClosePositionTerminationEvent): void {
    let entity = new ClosePositionTermination(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.marketIndexTermination = event.params.marketIndexTermination;
    entity.positionId = event.params.positionId;
    entity.user = event.params.user;
    entity.settlement = event.params.settlement;
    entity.closePositionTimeMs = event.params.closePositionTimeMs;
    entity.timeElapsedMs = event.params.timeElapsedMs;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleFinalizeMarketTermination(event: FinalizeMarketTerminationEvent): void {
    let entity = new FinalizeMarketTermination(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.marketIndexTermination = event.params.marketIndexTermination;
    entity.derivedNumber = event.params.derivedNumber;
    entity.salt = event.params.salt;
    entity.requestId = event.params.requestId;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleInitializeMarketTermination(event: InitializeMarketTerminationEvent): void {
    let entity = new InitializeMarketTermination(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.marketIndexTermination = event.params.marketIndexTermination;
    entity.requestId = event.params.requestId;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleOpenPositionTermination(event: OpenPositionTerminationEvent): void {
    let entity = new OpenPositionTermination(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.marketIndexTermination = event.params.marketIndexTermination;
    entity.positionId = event.params.positionId;
    entity.user = event.params.user;
    entity.amount = event.params.amount;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleStartMarketTermination(event: StartMarketTerminationEvent): void {
    let entity = new StartMarketTermination(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.marketIndexTermination = event.params.marketIndexTermination;
    entity.startTime = event.params.startTime;
    entity.randomNumber = event.params.randomNumber;
    entity.encryptedSalt = event.params.encryptedSalt;
    entity.requestId = event.params.requestId;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}
