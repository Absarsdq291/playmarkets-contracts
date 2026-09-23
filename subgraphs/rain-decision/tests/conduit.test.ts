import { AddRoute as AddRouteEvent } from "../generated/Conduit/Conduit";
import { AddRoute } from "../generated/schema";
import { handleAddRoute } from "../src/conduit";
import { createAddRouteEvent } from "./conduit-utils";
import { Address, BigInt, Bytes } from "@graphprotocol/graph-ts";
import { assert, describe, test, clearStore, beforeAll, afterAll } from "matchstick-as/assembly/index";

// Tests structure (matchstick-as >=0.5.0)
// https://thegraph.com/docs/en/developer/matchstick/#tests-structure-0-5-0

describe("Describe entity assertions", () => {
    beforeAll(() => {
        let asset = Address.fromString("0x0000000000000000000000000000000000000001");
        let index = BigInt.fromI32(234);
        let to = Address.fromString("0x0000000000000000000000000000000000000001");
        let data = Bytes.fromI32(1234567890);
        let value = BigInt.fromI32(234);
        let newAddRouteEvent = createAddRouteEvent(asset, index, to, data, value);
        handleAddRoute(newAddRouteEvent);
    });

    afterAll(() => {
        clearStore();
    });

    // For more test scenarios, see:
    // https://thegraph.com/docs/en/developer/matchstick/#write-a-unit-test

    test("AddRoute created and stored", () => {
        assert.entityCount("AddRoute", 1);

        // 0xa16081f360e3847006db660bae1c6d1b2e17ec2a is the default address used in newMockEvent() function
        assert.fieldEquals(
            "AddRoute",
            "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1",
            "asset",
            "0x0000000000000000000000000000000000000001"
        );
        assert.fieldEquals("AddRoute", "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1", "index", "234");
        assert.fieldEquals(
            "AddRoute",
            "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1",
            "to",
            "0x0000000000000000000000000000000000000001"
        );
        assert.fieldEquals("AddRoute", "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1", "data", "1234567890");
        assert.fieldEquals("AddRoute", "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1", "value", "234");

        // More assert options:
        // https://thegraph.com/docs/en/developer/matchstick/#asserts
    });
});
