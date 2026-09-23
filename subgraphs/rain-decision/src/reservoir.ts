import { BigInt, Bytes } from "@graphprotocol/graph-ts";

import {
    Absorb as AbsorbEvent,
    ConfigureAsset as ConfigureAssetEvent,
    Deposit as DepositEvent,
    Disburse as DisburseEvent,
    Withdraw as WithdrawEvent,
    WithdrawalReserved as WithdrawalReservedEvent,
    WithdrawalUnreserved as WithdrawalUnreservedEvent
} from "../generated/Reservoir/Reservoir";
import {
    Liquidity,
    Absorb,
    ConfigureAsset,
    Deposit,
    Disburse,
    Withdraw,
    WithdrawalReserved,
    WithdrawalUnreserved
} from "../generated/schema";

import { BIGINT_ZERO } from "./shared/constants";

export function handleAbsorb(event: AbsorbEvent): void {
    let entity = new Absorb(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.assets = event.params.assets;
    entity.cause = event.params.cause;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleConfigureAsset(event: ConfigureAssetEvent): void {
    let entity = new ConfigureAsset(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.state = event.params.state;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleDeposit(event: DepositEvent): void {
    let entity = new Deposit(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.sender = event.params.sender;
    entity.asset = event.params.asset;
    entity.receiver = event.params.receiver;
    entity.assets = event.params.assets;
    entity.shares = event.params.shares;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();

    updateLiquidity(event.params.receiver, event.params.asset, event.params.assets, true);
}

export function handleDisburse(event: DisburseEvent): void {
    let entity = new Disburse(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.asset = event.params.asset;
    entity.assets = event.params.assets;
    entity.winner = event.params.winner;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleWithdraw(event: WithdrawEvent): void {
    let entity = new Withdraw(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.sender = event.params.sender;
    entity.asset = event.params.asset;
    entity.receiver = event.params.receiver;
    entity.assets = event.params.assets;
    entity.shares = event.params.shares;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();

    updateLiquidity(event.params.sender, event.params.asset, event.params.assets, false);
}

export function handleWithdrawalReserved(event: WithdrawalReservedEvent): void {
    let entity = new WithdrawalReserved(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.sender = event.params.sender;
    entity.asset = event.params.asset;
    entity.receiver = event.params.receiver;
    entity.assets = event.params.assets;
    entity.shares = event.params.shares;
    entity.fees = event.params.fees;
    entity.activeQueueLength = event.params.activeQueueLength;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

export function handleWithdrawalUnreserved(event: WithdrawalUnreservedEvent): void {
    let entity = new WithdrawalUnreserved(event.transaction.hash.concatI32(event.logIndex.toI32()));
    entity.sender = event.params.sender;
    entity.asset = event.params.asset;
    entity.receiver = event.params.receiver;
    entity.assets = event.params.assets;
    entity.shares = event.params.shares;

    entity.blockNumber = event.block.number;
    entity.blockTimestamp = event.block.timestamp;
    entity.transactionHash = event.transaction.hash;

    entity.save();
}

function updateLiquidity(user: Bytes, asset: Bytes, assets: BigInt, isDeposit: boolean): void {
    const liquidityId = user.toHexString().concat("-").concat(asset.toHexString());
    let liquidity = Liquidity.load(liquidityId);

    if (!liquidity) {
        liquidity = new Liquidity(liquidityId);
        liquidity.user = user;
        liquidity.asset = asset;
        liquidity.allTimeDeposits = BIGINT_ZERO;
        liquidity.allTimeWithdraws = BIGINT_ZERO;
    }

    isDeposit
        ? (liquidity.allTimeDeposits = liquidity.allTimeDeposits.plus(assets))
        : (liquidity.allTimeWithdraws = liquidity.allTimeWithdraws.plus(assets));

    liquidity.save();
}
