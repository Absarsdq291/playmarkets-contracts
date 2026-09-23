import {
    PlinkoBetPlaced as PlinkoBetPlacedEvent,
    PlinkoBetResolved as PlinkoBetResolvedEvent
} from "../generated/PlinkoMarket/PlinkoMarket";
import { PlinkoBetPlaced, PlinkoBetResolved } from "../generated/schema";

import { BIGINT_ZERO } from "./shared/constants";

export function handlePlinkoBetPlaced(event: PlinkoBetPlacedEvent): void {
    let entity = new PlinkoBetPlaced(event.params.requestId.toString());
    entity.player = event.params.player;
    entity.amountBeforeFees = event.params.amountBeforeFees;
    entity.amountAfterFees = event.params.amountAfterFees;
    entity.fees = event.params.fees;
    entity.balls = event.params.balls;
    entity.risk = event.params.risk;
    entity.rows = event.params.rows;
    entity.requestId = event.params.requestId;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handlePlinkoBetResolved(event: PlinkoBetResolvedEvent): void {
    let entity = new PlinkoBetResolved(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.player = event.params.player;
    entity.amount = event.params.amount;
    entity.totalBetAmount = event.params.totalBetAmount;
    entity.balls = event.params.balls;
    entity.risk = event.params.risk;
    entity.rows = event.params.rows;
    entity.requestId = event.params.requestId;
    entity.payout = event.params.payout;
    entity.totalMultiplierByBallRatio = event.params.totalMultiplierByBallRatio;
    entity.inRangeMultipliers = event.params.inRangeMultipliers;
    entity.bucketCounts = event.params.bucketCounts;

    // The resolution carries net stakes only, so the pre-fee amount and the fee are carried over from the bet that
    // opened the request. A resolution without a matching bet cannot happen on chain, but the store may not hold it
    // when indexing starts after the bet was placed.
    let placed = PlinkoBetPlaced.load(event.params.requestId.toString());

    entity.amountBeforeFees = placed == null ? BIGINT_ZERO : placed.amountBeforeFees;
    entity.fees = placed == null ? BIGINT_ZERO : placed.fees;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}
