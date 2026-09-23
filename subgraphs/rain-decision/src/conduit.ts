import {
    Accept as AcceptEvent,
    AddRoute as AddRouteEvent,
    BuybackAndBurn as BuybackAndBurnEvent,
    BuybackAndBurnFallback as BuybackAndBurnFallbackEvent,
    RemoveRoute as RemoveRouteEvent
} from "../generated/Conduit/Conduit";
import { Accept, AddRoute, BuybackAndBurn, BuybackAndBurnFallback, RemoveRoute } from "../generated/schema";

export function handleAccept(event: AcceptEvent): void {
    let entity = new Accept(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.assets = event.params.assets;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleAddRoute(event: AddRouteEvent): void {
    let entity = new AddRoute(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.routeType = event.params.routeType;
    entity.path = event.params.path;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleBuybackAndBurn(event: BuybackAndBurnEvent): void {
    let entity = new BuybackAndBurn(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.assets = event.params.assets;
    entity.burned = event.params.burned;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleBuybackAndBurnFallback(event: BuybackAndBurnFallbackEvent): void {
    let entity = new BuybackAndBurnFallback(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.assets = event.params.assets;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleRemoveRoute(event: RemoveRouteEvent): void {
    let entity = new RemoveRoute(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}
