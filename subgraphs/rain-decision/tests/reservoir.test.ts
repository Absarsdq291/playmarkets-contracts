import { Absorb as AbsorbEvent } from "../generated/Reservoir/Reservoir";
import { Absorb } from "../generated/schema";
import { handleAbsorb } from "../src/reservoir";
import { createAbsorbEvent } from "./reservoir-utils";
import { Address, BigInt, Bytes } from "@graphprotocol/graph-ts";
import { assert, describe, test, clearStore, beforeAll, afterAll } from "matchstick-as/assembly/index";

// Tests structure (matchstick-as >=0.5.0)
// https://thegraph.com/docs/en/developer/matchstick/#tests-structure-0-5-0

describe("Describe entity assertions", () => {
    beforeAll(() => {
        let asset = Address.fromString("0x0000000000000000000000000000000000000001");
        let assets = BigInt.fromI32(234);
        let cause = 123;
        let newAbsorbEvent = createAbsorbEvent(asset, assets, cause);
        handleAbsorb(newAbsorbEvent);
    });

    afterAll(() => {
        clearStore();
    });

    // For more test scenarios, see:
    // https://thegraph.com/docs/en/developer/matchstick/#write-a-unit-test

    test("Absorb created and stored", () => {
        assert.entityCount("Absorb", 1);

        // 0xa16081f360e3847006db660bae1c6d1b2e17ec2a is the default address used in newMockEvent() function
        assert.fieldEquals(
            "Absorb",
            "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1",
            "asset",
            "0x0000000000000000000000000000000000000001"
        );
        assert.fieldEquals("Absorb", "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1", "assets", "234");
        assert.fieldEquals("Absorb", "0xa16081f360e3847006db660bae1c6d1b2e17ec2a-1", "cause", "123");

        // More assert options:
        // https://thegraph.com/docs/en/developer/matchstick/#asserts
    });
});
