// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { Test } from "forge-std/Test.sol";

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import { BlackjackMarket } from "../contracts/BlackjackMarket.sol";
import { HoldemMarket } from "../contracts/HoldemMarket.sol";
import { OmahaMarket } from "../contracts/OmahaMarket.sol";

interface IV1Market {
    function asset() external view returns (address);
    function signer() external view returns (address);
    function entryPoint() external view returns (address);
    function gameIndex() external view returns (uint256);
    function paused() external view returns (bool);
    function hasRole(bytes32 role, address account) external view returns (bool);
    function eip712Domain()
        external
        view
        returns (bytes1, string memory, string memory, uint256, address, bytes32, uint256[] memory);
    function upgradeToAndCall(address newImplementation, bytes memory data) external payable;
    function rainEnterCallback(IERC20 asset, address from, uint256 assets, uint256 iterations) external;
}

/// @dev Rehearses upgrading the live development-v1 card markets on an Arbitrum fork: state must read back unchanged
/// and the entry point must still be able to pull funds through the market. Opt in with `FORK_V1=true`.
contract UpgradeV1ForkTest is Test {
    bytes32 private constant OWNER_ROLE = keccak256("Owner");
    bytes32 private constant CALLER_ROLE = keccak256("Caller");
    bytes32 private constant OPERATOR_ROLE = keccak256("Operator");

    bytes32 private constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    /// @dev Games read before and after, counting back from the current one.
    uint256 private constant GAMES = 25;

    address private owner;

    function setUp() public {
        if (!vm.envOr("FORK_V1", false)) {
            vm.skip(true);
        }

        vm.createSelectFork(vm.envString("URL_DEVELOPMENT"));
        owner = vm.envAddress("INITIAL_OWNER_ADDRESS");
    }

    function test_upgradeHoldem() public {
        _rehearse(vm.envAddress("HOLDEM_MARKET_ADDRESS_DEVELOPMENT_V1"), address(new HoldemMarket()));
    }

    function test_upgradeOmaha() public {
        _rehearse(vm.envAddress("OMAHA_MARKET_ADDRESS_DEVELOPMENT_V1"), address(new OmahaMarket()));
    }

    function test_upgradeBlackjack() public {
        _rehearse(vm.envAddress("BLACKJACK_MARKET_ADDRESS_DEVELOPMENT_V1"), address(new BlackjackMarket()));
    }

    function _rehearse(address proxy, address newImplementation) private {
        IV1Market market = IV1Market(proxy);

        bytes memory before = _snapshot(proxy);
        address oldImplementation = address(uint160(uint256(vm.load(proxy, IMPLEMENTATION_SLOT))));

        assertTrue(market.hasRole(OWNER_ROLE, owner), "deployer is not owner");

        vm.prank(owner);
        market.upgradeToAndCall(newImplementation, "");

        assertEq(address(uint160(uint256(vm.load(proxy, IMPLEMENTATION_SLOT)))), newImplementation, "not upgraded");
        assertTrue(oldImplementation != newImplementation);
        assertEq(_snapshot(proxy), before, "state reads back differently after the upgrade");

        // The entry point must still pass the role check on the callback every buy goes through.
        address entryPoint = market.entryPoint();
        IERC20 asset = IERC20(market.asset());
        vm.prank(entryPoint);
        market.rainEnterCallback(asset, address(this), 0, 1);

        // And the owner must still be able to upgrade again.
        assertTrue(market.hasRole(OWNER_ROLE, owner), "owner lost");
    }

    /// @dev Everything an upgrade could misread: addresses, roles, the EIP-712 domain and raw game data.
    function _snapshot(address proxy) private view returns (bytes memory) {
        IV1Market market = IV1Market(proxy);
        address entryPoint = market.entryPoint();
        uint256 current = market.gameIndex();

        bytes memory state = abi.encode(
            market.asset(),
            market.signer(),
            entryPoint,
            current,
            market.paused(),
            market.hasRole(OPERATOR_ROLE, entryPoint),
            market.hasRole(OWNER_ROLE, owner)
        );

        (, string memory name, string memory version, , , , ) = market.eip712Domain();
        state = abi.encode(state, name, version);

        uint256 first = current > GAMES ? current - GAMES : 0;

        for (uint256 i = first; i <= current; i++) {
            (bool ok, bytes memory game) = proxy.staticcall(abi.encodeWithSignature("gameData(uint256)", i));
            require(ok, "gameData reverted");
            state = abi.encode(state, game);
        }

        return state;
    }
}
