import { BigInt, Bytes } from "@graphprotocol/graph-ts";

import {
    Buy as BuyEvent,
    FinalizeGame as FinalizeGameEvent,
    FinalizeRound as FinalizeRoundEvent,
    Sell as SellEvent,
    StartBlackjack as StartBlackjackEvent
} from "../generated/BlackjackMarket/BlackjackMarket";
import { BlackjackPosition, Buy, FinalizeGame, FinalizeRound, Sell, StartBlackjack } from "../generated/schema";

import { BIGINT_ZERO } from "./shared/constants";
import { gameOutcome } from "./shared/blackjack";

export function handleBuy(event: BuyEvent): void {
    let position = loadPosition(event.params.user, event.params.gameIndex, event.params.gameOutcome);

    position.totalSharesBought = position.totalSharesBought.plus(event.params.shares);
    position.currentShares = position.currentShares.plus(event.params.shares);
    position.totalAmountSpent = position.totalAmountSpent.plus(event.params.amountBeforeFees);
    position.netAmountChange = position.totalAmountReceived.minus(position.totalAmountSpent);
    position.save();

    let entity = new Buy(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.user = event.params.user;
    entity.gameIndex = event.params.gameIndex;
    entity.gameOutcome = gameOutcome(event.params.gameOutcome);
    entity.amountBeforeFees = event.params.amountBeforeFees;
    entity.amountAfterFees = event.params.amountAfterFees;
    entity.fees = event.params.fees;
    entity.shares = event.params.shares;
    entity.position = position.id;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleSell(event: SellEvent): void {
    let position = loadPosition(event.params.user, event.params.gameIndex, event.params.gameOutcome);

    position.totalSharesSold = position.totalSharesSold.plus(event.params.shares);
    position.currentShares = position.currentShares.minus(event.params.shares);
    position.totalAmountReceived = position.totalAmountReceived.plus(event.params.amount);
    position.netAmountChange = position.totalAmountReceived.minus(position.totalAmountSpent);
    position.save();

    let entity = new Sell(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.user = event.params.user;
    entity.gameIndex = event.params.gameIndex;
    entity.gameOutcome = gameOutcome(event.params.gameOutcome);
    entity.amount = event.params.amount;
    entity.shares = event.params.shares;
    entity.position = position.id;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleStartBlackjack(event: StartBlackjackEvent): void {
    let entity = new StartBlackjack(event.params.gameIndex.toString());
    entity.gameIndex = event.params.gameIndex;
    entity.randomNumber = event.params.randomNumber;
    entity.requestId = event.params.requestId;
    entity.blackjackStartTime = event.params.blackjackStartTime;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleFinalizeRound(event: FinalizeRoundEvent): void {
    let entity = new FinalizeRound(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.gameIndex = event.params.gameIndex;
    entity.roundIndex = event.params.roundIndex;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleFinalizeGame(event: FinalizeGameEvent): void {
    let entity = new FinalizeGame(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.gameOutcome = gameOutcome(event.params.gameOutcome);
    entity.finalizedGame = event.params.finalizedGame;
    entity.currentGame = event.params.currentGame;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

/**
 * @dev A position is held per user, per game and per outcome, since a user may back more than one outcome in the
 * same game and each of those is settled separately.
 */
function loadPosition(user: Bytes, gameIndex: BigInt, outcome: i32): BlackjackPosition {
    let id = user.toHexString() + "-" + gameIndex.toString() + "-" + gameOutcome(outcome);
    let position = BlackjackPosition.load(id);

    if (position != null) {
        return position;
    }

    position = new BlackjackPosition(id);
    position.user = user;
    position.gameIndex = gameIndex;
    position.gameOutcome = gameOutcome(outcome);
    position.totalSharesBought = BIGINT_ZERO;
    position.totalSharesSold = BIGINT_ZERO;
    position.currentShares = BIGINT_ZERO;
    position.totalAmountSpent = BIGINT_ZERO;
    position.totalAmountReceived = BIGINT_ZERO;
    position.netAmountChange = BIGINT_ZERO;

    return position;
}
