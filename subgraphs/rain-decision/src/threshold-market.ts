import {
    OpenPositionThreshold as OpenPositionThresholdEvent,
    ClosePositionThreshold as ClosePositionThresholdEvent
} from "../generated/ThresholdMarket/ThresholdMarket";
import { OpenPositionThreshold, ClosePositionThreshold } from "../generated/schema";

export function handleOpenPositionThreshold(event: OpenPositionThresholdEvent): void {
    let entity = new OpenPositionThreshold(event.params.requestId.toString());
    entity.positionId = event.params.positionId;
    entity.user = event.params.user;
    entity.amount = event.params.amount;
    entity.line = event.params.line;
    entity.requestId = event.params.requestId;
    entity.originalAmount = event.params.originalAmount;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleClosePositionThreshold(event: ClosePositionThresholdEvent): void {
    let openPositionThresholdId = event.params.requestId.toString();
    let openPositionThreshold = OpenPositionThreshold.load(openPositionThresholdId);
    if (!openPositionThreshold) return;

    let entity = new ClosePositionThreshold(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.positionId = event.params.positionId;
    entity.user = event.params.user;
    entity.amount = openPositionThreshold.amount;
    entity.line = openPositionThreshold.line;
    entity.settlement = event.params.settlement;
    entity.positionState = event.params.positionState;
    entity.normalizedRandomLine = event.params.normalizedRandomLine;
    entity.requestId = event.params.requestId;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}
