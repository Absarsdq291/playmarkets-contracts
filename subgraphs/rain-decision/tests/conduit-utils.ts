import {
    AddRoute,
    BuybackAndBurn,
    Deposit,
    Initialized,
    RemoveRoute,
    RoleAdminChanged,
    RoleGranted,
    RoleRevoked,
    Upgraded
} from "../generated/Conduit/Conduit";
import { ethereum, Address, BigInt, Bytes } from "@graphprotocol/graph-ts";
import { newMockEvent } from "matchstick-as";

export function createAddRouteEvent(asset: Address, index: BigInt, to: Address, data: Bytes, value: BigInt): AddRoute {
    let addRouteEvent = changetype<AddRoute>(newMockEvent());

    addRouteEvent.parameters = new Array();

    addRouteEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));
    addRouteEvent.parameters.push(new ethereum.EventParam("index", ethereum.Value.fromUnsignedBigInt(index)));
    addRouteEvent.parameters.push(new ethereum.EventParam("to", ethereum.Value.fromAddress(to)));
    addRouteEvent.parameters.push(new ethereum.EventParam("data", ethereum.Value.fromBytes(data)));
    addRouteEvent.parameters.push(new ethereum.EventParam("value", ethereum.Value.fromUnsignedBigInt(value)));

    return addRouteEvent;
}

export function createBuybackAndBurnEvent(burned: BigInt): BuybackAndBurn {
    let buybackAndBurnEvent = changetype<BuybackAndBurn>(newMockEvent());

    buybackAndBurnEvent.parameters = new Array();

    buybackAndBurnEvent.parameters.push(new ethereum.EventParam("burned", ethereum.Value.fromUnsignedBigInt(burned)));

    return buybackAndBurnEvent;
}

export function createDepositEvent(asset: Address, assets: BigInt): Deposit {
    let depositEvent = changetype<Deposit>(newMockEvent());

    depositEvent.parameters = new Array();

    depositEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));
    depositEvent.parameters.push(new ethereum.EventParam("assets", ethereum.Value.fromUnsignedBigInt(assets)));

    return depositEvent;
}

export function createInitializedEvent(version: BigInt): Initialized {
    let initializedEvent = changetype<Initialized>(newMockEvent());

    initializedEvent.parameters = new Array();

    initializedEvent.parameters.push(new ethereum.EventParam("version", ethereum.Value.fromUnsignedBigInt(version)));

    return initializedEvent;
}

export function createRemoveRouteEvent(asset: Address): RemoveRoute {
    let removeRouteEvent = changetype<RemoveRoute>(newMockEvent());

    removeRouteEvent.parameters = new Array();

    removeRouteEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));

    return removeRouteEvent;
}

export function createRoleAdminChangedEvent(
    role: Bytes,
    previousAdminRole: Bytes,
    newAdminRole: Bytes
): RoleAdminChanged {
    let roleAdminChangedEvent = changetype<RoleAdminChanged>(newMockEvent());

    roleAdminChangedEvent.parameters = new Array();

    roleAdminChangedEvent.parameters.push(new ethereum.EventParam("role", ethereum.Value.fromFixedBytes(role)));
    roleAdminChangedEvent.parameters.push(
        new ethereum.EventParam("previousAdminRole", ethereum.Value.fromFixedBytes(previousAdminRole))
    );
    roleAdminChangedEvent.parameters.push(
        new ethereum.EventParam("newAdminRole", ethereum.Value.fromFixedBytes(newAdminRole))
    );

    return roleAdminChangedEvent;
}

export function createRoleGrantedEvent(role: Bytes, account: Address, sender: Address): RoleGranted {
    let roleGrantedEvent = changetype<RoleGranted>(newMockEvent());

    roleGrantedEvent.parameters = new Array();

    roleGrantedEvent.parameters.push(new ethereum.EventParam("role", ethereum.Value.fromFixedBytes(role)));
    roleGrantedEvent.parameters.push(new ethereum.EventParam("account", ethereum.Value.fromAddress(account)));
    roleGrantedEvent.parameters.push(new ethereum.EventParam("sender", ethereum.Value.fromAddress(sender)));

    return roleGrantedEvent;
}

export function createRoleRevokedEvent(role: Bytes, account: Address, sender: Address): RoleRevoked {
    let roleRevokedEvent = changetype<RoleRevoked>(newMockEvent());

    roleRevokedEvent.parameters = new Array();

    roleRevokedEvent.parameters.push(new ethereum.EventParam("role", ethereum.Value.fromFixedBytes(role)));
    roleRevokedEvent.parameters.push(new ethereum.EventParam("account", ethereum.Value.fromAddress(account)));
    roleRevokedEvent.parameters.push(new ethereum.EventParam("sender", ethereum.Value.fromAddress(sender)));

    return roleRevokedEvent;
}

export function createUpgradedEvent(implementation: Address): Upgraded {
    let upgradedEvent = changetype<Upgraded>(newMockEvent());

    upgradedEvent.parameters = new Array();

    upgradedEvent.parameters.push(
        new ethereum.EventParam("implementation", ethereum.Value.fromAddress(implementation))
    );

    return upgradedEvent;
}
