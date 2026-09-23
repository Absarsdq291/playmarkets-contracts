import {
    Absorb,
    Disburse,
    Initialized,
    RoleAdminChanged,
    RoleGranted,
    RoleRevoked,
    UpdateAsset,
    UpdateConduit,
    Upgraded
} from "../generated/Reservoir/Reservoir";
import { ethereum, Address, BigInt, Bytes } from "@graphprotocol/graph-ts";
import { newMockEvent } from "matchstick-as";

export function createAbsorbEvent(asset: Address, assets: BigInt, cause: i32): Absorb {
    let absorbEvent = changetype<Absorb>(newMockEvent());

    absorbEvent.parameters = new Array();

    absorbEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));
    absorbEvent.parameters.push(new ethereum.EventParam("assets", ethereum.Value.fromUnsignedBigInt(assets)));
    absorbEvent.parameters.push(
        new ethereum.EventParam("cause", ethereum.Value.fromUnsignedBigInt(BigInt.fromI32(cause)))
    );

    return absorbEvent;
}

export function createDisburseEvent(asset: Address, assets: BigInt, winner: Address): Disburse {
    let disburseEvent = changetype<Disburse>(newMockEvent());

    disburseEvent.parameters = new Array();

    disburseEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));
    disburseEvent.parameters.push(new ethereum.EventParam("assets", ethereum.Value.fromUnsignedBigInt(assets)));
    disburseEvent.parameters.push(new ethereum.EventParam("winner", ethereum.Value.fromAddress(winner)));

    return disburseEvent;
}

export function createInitializedEvent(version: BigInt): Initialized {
    let initializedEvent = changetype<Initialized>(newMockEvent());

    initializedEvent.parameters = new Array();

    initializedEvent.parameters.push(new ethereum.EventParam("version", ethereum.Value.fromUnsignedBigInt(version)));

    return initializedEvent;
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

export function createUpdateAssetEvent(asset: Address, state: boolean): UpdateAsset {
    let updateAssetEvent = changetype<UpdateAsset>(newMockEvent());

    updateAssetEvent.parameters = new Array();

    updateAssetEvent.parameters.push(new ethereum.EventParam("asset", ethereum.Value.fromAddress(asset)));
    updateAssetEvent.parameters.push(new ethereum.EventParam("state", ethereum.Value.fromBoolean(state)));

    return updateAssetEvent;
}

export function createUpdateConduitEvent(newConduit: Address, oldConduit: Address): UpdateConduit {
    let updateConduitEvent = changetype<UpdateConduit>(newMockEvent());

    updateConduitEvent.parameters = new Array();

    updateConduitEvent.parameters.push(new ethereum.EventParam("newConduit", ethereum.Value.fromAddress(newConduit)));
    updateConduitEvent.parameters.push(new ethereum.EventParam("oldConduit", ethereum.Value.fromAddress(oldConduit)));

    return updateConduitEvent;
}

export function createUpgradedEvent(implementation: Address): Upgraded {
    let upgradedEvent = changetype<Upgraded>(newMockEvent());

    upgradedEvent.parameters = new Array();

    upgradedEvent.parameters.push(
        new ethereum.EventParam("implementation", ethereum.Value.fromAddress(implementation))
    );

    return upgradedEvent;
}
