// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { ERC1967Proxy } from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { ERC20 } from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { HoldemMarket } from "../contracts/HoldemMarket.sol";
import { IDrandBeacon } from "../contracts/interfaces/IDrandBeacon.sol";
import { IEntryPoint } from "../contracts/interfaces/IEntryPoint.sol";
import { IPokerMarket } from "../contracts/interfaces/IPokerMarket.sol";
import { IPlaymarketsEnterCallback } from "../contracts/interfaces/IPlaymarketsEnterCallback.sol";

contract MockToken is ERC20("Mock", "MCK") {
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// @dev Just enough entry point for a market to run: pulls funds in on `enter`, no fees, no-ops otherwise.
contract MockEntryPoint {
    function enter(IERC20 asset, address from, uint256 assets, uint256 iterations, bytes memory)
        external
        returns (uint256, uint256, uint256)
    {
        IPlaymarketsEnterCallback(msg.sender).playmarketsEnterCallback(asset, from, assets, iterations);
        return (assets, assets * iterations, assets);
    }

    function settle(IERC20, address, uint8, uint256) external {}

    function restore(IERC20, bytes memory) external {}

    function dequeue(bytes memory) external {}
}

/// @dev Drives the drand path of the poker markets end to end. `OmahaMarket` is byte for byte the same code.
contract PokerMarketTest is Test {
    /// @dev Live quicknet round 1000000, the same vector `DrandBeacon.t.sol` checks.
    uint256 private constant ROUND = 1_000_000;
    bytes private constant ROUND_SIGNATURE =
        hex"0000000000000000000000000000000003ad29e4c409f9470fc2ef02f90214df49e02b441a1a241a82d622d9f608ef98fd8b11a029f1bee9d9e83b45088abe720000000000000000000000000000000001776ff7408b39c5f6f9fa50746efd7eea17fbb61f2e7b9c849ff0528e5a3deeedd029d0df345199963d75ba93b5a02a";
    bytes32 private constant ROUND_RANDOMNESS = 0xb22aad4794f7451896f7a371aa46106fd84d919f3f569acd5b2fddf1d1440af3;

    /// @dev quicknet round 1, a valid signature for the wrong round.
    bytes private constant OTHER_ROUND_SIGNATURE =
        hex"00000000000000000000000000000000155e7cb2d5c613ee0b2e28d6750aabbb78c39dcc96bd9d38c2c2e12198df95571de8e8e402a0cc48871c7089a2b3af4b000000000000000000000000000000000fbb74ee8788264320f2501b0fa0dd56363bcec5ce4b113b2bf1de6e331116c79191af99234824f03aeb10ab1c4c7771";

    /// @dev Last moment at which the round after `block.timestamp` is still `ROUND`.
    uint256 private constant PAUSE_TIME = 1_692_803_367 + (ROUND - 2) * 3;

    bytes private constant SEED = "server seed";

    HoldemMarket private market;
    MockToken private token;

    address private caller = makeAddr("caller");
    address private user = makeAddr("user");
    address private signer;
    uint256 private signerKey;

    function setUp() public {
        (signer, signerKey) = makeAddrAndKey("signer");

        token = new MockToken();
        MockEntryPoint entryPoint = new MockEntryPoint();

        market = HoldemMarket(
            address(
                new ERC1967Proxy(
                    address(new HoldemMarket()),
                    abi.encodeCall(
                        HoldemMarket.initialize,
                        (IERC20(address(token)), caller, signer, IEntryPoint(address(entryPoint)))
                    )
                )
            )
        );

        token.mint(user, 100 ether);
        vm.prank(user);
        token.approve(address(market), type(uint256).max);

        vm.warp(PAUSE_TIME - 60);
        _buy();

        vm.warp(PAUSE_TIME);
        vm.prank(caller);
        market.pause();
    }

    function test_pause_targetsRoundAfterBettingCloses() public view {
        (, , , , , , uint256 randomnessRound, ) = market.gameData(0);
        assertEq(randomnessRound, ROUND);
        assertGt(market.drandRoundTime(ROUND), block.timestamp);
    }

    function test_fullGame_settlesAgainstVerifiedBeaconRound() public {
        _finalizeRound(ROUND_SIGNATURE);

        bytes32 randomness = keccak256(abi.encode(bytes32(0), ROUND_RANDOMNESS));
        (, , , , , uint256 roundIndex, , bytes32 stored) = market.gameData(0);
        assertEq(stored, randomness);
        assertEq(roundIndex, 1);

        vm.prank(caller);
        market.pause();

        bytes32 finalRandomness = keccak256(abi.encode(SEED, randomness));
        _finalizeGame(finalRandomness, 1);

        assertTrue(!market.isActive(0));
        assertEq(market.gameIndex(), 1);
    }

    function test_finalizeRound_rejectsSignatureOfAnotherRound() public {
        vm.expectRevert(IDrandBeacon.InvalidRandomnessSignature.selector);
        _finalizeRound(OTHER_ROUND_SIGNATURE);
    }

    function test_finalizeGame_revertsBeforeAnyVerifiedRound() public {
        vm.expectRevert(IPokerMarket.RandomnessNotResolved.selector);
        _finalizeGame(keccak256(abi.encode(SEED, bytes32(0))), 0);
    }

    function _buy() private {
        uint256 deadline = block.timestamp + 100;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "Buy(uint8 gameOutcome,bytes32 encryptedSalt,uint256 amount,uint256 gameIndex,uint256 deadline,uint256 roundIndex,address user)"
                ),
                IPokerMarket.GameOutcome.PLAYER1,
                keccak256(SEED),
                1 ether,
                uint256(0),
                deadline,
                uint256(0),
                user
            )
        );

        vm.prank(user);
        market.buy(IPokerMarket.GameOutcome.PLAYER1, 1 ether, keccak256(SEED), _sign(structHash), deadline);
    }

    function _finalizeRound(bytes memory beaconSignature) private {
        uint256 price = 0.25 ether;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "FinalizeRound(uint256 player1BuyPrice,uint256 player2BuyPrice,uint256 player3BuyPrice,uint256 pushBuyPrice,uint256 player1SellPrice,uint256 player2SellPrice,uint256 player3SellPrice,uint256 pushSellPrice,uint256 gameIndex,uint256 roundIndex,address user)"
                ),
                price,
                price,
                price,
                price,
                price,
                price,
                price,
                price,
                uint256(0),
                uint256(0),
                caller
            )
        );

        bytes memory signature = _sign(structHash);

        vm.prank(caller);
        market.finalizeRound(price, price, price, price, price, price, price, price, beaconSignature, signature);
    }

    function _finalizeGame(bytes32 finalRandomness, uint256 roundIndex) private {
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "FinalizeGame(uint8 gameOutcome,bytes32 finalRandomness,uint256 gameIndex,uint256 roundIndex,address user)"
                ),
                IPokerMarket.GameOutcome.PLAYER1,
                finalRandomness,
                uint256(0),
                roundIndex,
                caller
            )
        );

        bytes memory signature = _sign(structHash);

        vm.prank(caller);
        market.finalizeGame(IPokerMarket.GameOutcome.PLAYER1, SEED, finalRandomness, signature);
    }

    function _sign(bytes32 structHash) private view returns (bytes memory) {
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("HoldemMarket"),
                keccak256("1"),
                block.chainid,
                address(market)
            )
        );

        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            signerKey,
            keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash))
        );

        return abi.encodePacked(r, s, v);
    }
}
