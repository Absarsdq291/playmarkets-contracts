// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { BonusClaim } from "../contracts/modules/BonusClaim.sol";
import { IEntryPoint } from "../contracts/interfaces/IEntryPoint.sol";
import { IncorrectSignatureRecovery } from "../contracts/shared/Errors.sol";

/// @dev Exposes the calendar month the monthly cap is kept per.
contract BonusClaimHarness is BonusClaim {
    function monthOf(uint256 timestamp) external pure returns (uint256) {
        return _monthOf(timestamp);
    }
}

/// @dev Records what the claim contract asks the entry point to settle.
contract ClaimEntryPoint {
    address public lastParticipant;
    uint256 public lastSettlement;
    uint256 public settlements;

    function settle(IERC20, address participant, uint8, uint256 settlement) external {
        lastParticipant = participant;
        lastSettlement = settlement;
        settlements++;
    }
}

contract BonusClaimTest is Test {
    bytes32 private constant CLAIM_TYPEHASH =
        keccak256("Claim(address user,address asset,uint256 amount,uint256 nonce,uint256 deadline)");

    uint256 private constant MAX_CLAIM = 200e6;
    uint256 private constant MONTHLY_CAP = 400e6;
    uint256 private constant DAILY_CAP = 300e6;

    BonusClaimHarness private claims;
    ClaimEntryPoint private entryPoint;
    address private asset = makeAddr("usdt");
    address private alice = makeAddr("alice");
    address private signer;
    uint256 private signerKey;

    function setUp() public {
        (signer, signerKey) = makeAddrAndKey("signer");
        entryPoint = new ClaimEntryPoint();

        claims = BonusClaimHarness(
            address(
                new ERC1967Proxy(
                    address(new BonusClaimHarness()),
                    abi.encodeCall(
                        BonusClaim.initialize,
                        (
                            address(this),
                            signer,
                            IEntryPoint(address(entryPoint)),
                            IERC20(asset),
                            MAX_CLAIM,
                            MONTHLY_CAP,
                            DAILY_CAP
                        )
                    )
                )
            )
        );
    }

    function test_claim_paysThroughTheEntryPointOnce() public {
        bytes memory signature = _sign(alice, 150e6, 1, block.timestamp);

        vm.prank(alice);
        claims.claim(150e6, 1, block.timestamp, signature);

        assertEq(entryPoint.lastParticipant(), alice, "paid to the claimer");
        assertEq(entryPoint.lastSettlement(), 150e6, "the signed amount");
        assertTrue(claims.isNonceUsed(alice, 1), "nonce spent");

        vm.prank(alice);
        vm.expectRevert(BonusClaim.NonceAlreadyUsed.selector);
        claims.claim(150e6, 1, block.timestamp, signature);
    }

    /// @dev A claim signed for alice cannot be submitted by anyone else, or for another amount.
    function test_claim_revertsForAnotherCallerOrAmount() public {
        bytes memory signature = _sign(alice, 100e6, 1, block.timestamp);

        vm.prank(makeAddr("bob"));
        vm.expectRevert(IncorrectSignatureRecovery.selector);
        claims.claim(100e6, 1, block.timestamp, signature);

        vm.prank(alice);
        vm.expectRevert(IncorrectSignatureRecovery.selector);
        claims.claim(101e6, 1, block.timestamp, signature);
    }

    function test_claim_revertsPastTheDeadline() public {
        // Fixed times: under via-IR a variable copied from `block.timestamp` is re-read after `vm.warp`.
        uint256 deadline = 1_000_000;
        bytes memory signature = _sign(alice, 100e6, 1, deadline);
        vm.warp(1_000_001);

        vm.prank(alice);
        vm.expectRevert(BonusClaim.ClaimExpired.selector);
        claims.claim(100e6, 1, deadline, signature);
    }

    /// @dev The caps hold even against validly signed claims, so a leaked signer key has a bounded cost.
    function test_claim_capsPerClaimAndPerDay() public {
        uint256 deadline = block.timestamp + 2 days;
        bytes memory overCap = _sign(alice, MAX_CLAIM + 1, 1, deadline);

        vm.prank(alice);
        vm.expectRevert(BonusClaim.ExceededMaxClaim.selector);
        claims.claim(MAX_CLAIM + 1, 1, deadline, overCap);

        bytes memory first = _sign(alice, 200e6, 2, deadline);
        bytes memory second = _sign(alice, 150e6, 3, deadline);

        vm.prank(alice);
        claims.claim(200e6, 2, deadline, first);

        vm.prank(alice);
        vm.expectRevert(BonusClaim.ExceededDailyCap.selector);
        claims.claim(150e6, 3, deadline, second);

        vm.warp(block.timestamp + 1 days);
        vm.prank(alice);
        claims.claim(150e6, 3, deadline, second);

        assertEq(entryPoint.settlements(), 2, "two claims paid");
    }

    /// @dev Each user is capped per calendar month, and the cap resets on the 1st, not 30 days later.
    function test_claim_capsEachUserPerCalendarMonth() public {
        uint256 deadline = type(uint256).max;
        vm.warp(1_792_540_800); // 2026-10-21

        vm.prank(alice);
        claims.claim(200e6, 1, deadline, _sign(alice, 200e6, 1, deadline));
        vm.warp(block.timestamp + 1 days);
        vm.prank(alice);
        claims.claim(200e6, 2, deadline, _sign(alice, 200e6, 2, deadline));

        bytes memory third = _sign(alice, 1, 3, deadline);
        vm.warp(1_793_491_199); // 2026-10-31 23:59:59
        vm.prank(alice);
        vm.expectRevert(BonusClaim.ExceededMonthlyCap.selector);
        claims.claim(1, 3, deadline, third);

        // Another user is not affected by alice's month.
        address bob = makeAddr("bob");
        vm.prank(bob);
        claims.claim(1, 1, deadline, _sign(bob, 1, 1, deadline));

        vm.warp(1_793_491_200); // 2026-11-01 00:00:00
        vm.prank(alice);
        claims.claim(1, 3, deadline, third);
    }

    function test_monthOf_matchesTheCalendar() public view {
        assertEq(claims.monthOf(0), 1970 * 12, "1970-01");
        assertEq(claims.monthOf(1_793_491_199), 2026 * 12 + 9, "2026-10-31 23:59:59");
        assertEq(claims.monthOf(1_793_491_200), 2026 * 12 + 10, "2026-11-01");
        assertEq(claims.monthOf(1_798_761_599), 2026 * 12 + 11, "2026-12-31 23:59:59");
        assertEq(claims.monthOf(1_798_761_600), 2027 * 12, "2027-01-01");
        assertEq(claims.monthOf(1_835_438_400), 2028 * 12 + 1, "2028-02-29, leap day");
        assertEq(claims.monthOf(1_835_481_600), 2028 * 12 + 2, "2028-03-01");
    }

    /// @dev Day by day across four centuries the month number never skips or goes back.
    function testFuzz_monthOf_stepsOneMonthAtATime(uint256 day) public view {
        day = bound(day, 0, 146_097);
        uint256 today = claims.monthOf(day * 1 days);
        uint256 tomorrow = claims.monthOf((day + 1) * 1 days);

        assertTrue(tomorrow == today || tomorrow == today + 1);
    }

    function test_claim_revertsWhilePaused() public {
        bytes memory signature = _sign(alice, 100e6, 1, block.timestamp);
        claims.pause();

        vm.prank(alice);
        vm.expectRevert();
        claims.claim(100e6, 1, block.timestamp, signature);
    }

    function _sign(address user, uint256 amount, uint256 nonce, uint256 deadline) private view returns (bytes memory) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("BonusClaim"),
                keccak256("1"),
                block.chainid,
                address(claims)
            )
        );
        bytes32 structHash = keccak256(abi.encode(CLAIM_TYPEHASH, user, asset, amount, nonce, deadline));

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(signerKey, keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash)));

        return abi.encodePacked(r, s, v);
    }
}
