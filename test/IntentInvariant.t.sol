// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IntentSettlement} from "../src/IntentSettlement.sol";
import {MockUSDC, BoundVerifier} from "./IntentSettlement.t.sol";

contract IntentHandler is Test {
    IntentSettlement public s; MockUSDC public usdc;
    address public agent = address(0x2); address public solver = address(0x3);
    bytes32[] public activeIds;
    uint256 public expectedEscrow;

    constructor(IntentSettlement _s, MockUSDC _usdc) { s = _s; usdc = _usdc; }

    function create(uint256 fee) external {
        fee = bound(fee, 1, 1000e6);
        vm.prank(agent);
        try s.createIntent(address(usdc), fee, keccak256(abi.encode(fee, activeIds.length)), 60) returns (bytes32 id) {
            activeIds.push(id);
            expectedEscrow += fee;
        } catch {}
    }

    function settle(uint256 idx) external {
        if (activeIds.length == 0) return;
        bytes32 id = activeIds[idx % activeIds.length];
        (,, uint256 maxFee, bytes32 req,, bool settled, bool refunded) = s.intents(id);
        if (settled || refunded) return;
        bytes memory p = abi.encodePacked(keccak256(abi.encodePacked(id, solver, req)));
        vm.prank(solver);
        try s.settleIntent(id, p, hex"01") { expectedEscrow -= maxFee; } catch {}
    }

    function refund(uint256 idx) external {
        if (activeIds.length == 0) return;
        bytes32 id = activeIds[idx % activeIds.length];
        (,, uint256 maxFee,,, bool settled, bool refunded) = s.intents(id);
        if (settled || refunded) return;
        vm.warp(block.timestamp + 61);
        try s.refundExpiredIntent(id) { expectedEscrow -= maxFee; } catch {}
    }
}

contract IntentInvariantTest is Test {
    IntentSettlement s; MockUSDC usdc; IntentHandler handler;

    function setUp() public {
        usdc = new MockUSDC();
        s = new IntentSettlement(address(new BoundVerifier()));
        s.setAllowedStablecoin(address(usdc), true);
        usdc.mint(address(0x2), 100_000_000e6);
        vm.prank(address(0x2)); usdc.approve(address(s), type(uint256).max);
        vm.prank(address(0x1)); s.configureAgent(address(0x2), 10_000_000e6, uint64(block.timestamp + 365 days));

        handler = new IntentHandler(s, usdc);
        targetContract(address(handler));
    }

    function invariant_SolvencyAlwaysHolds() public view {
        assertGe(usdc.balanceOf(address(s)), handler.expectedEscrow());
    }
}
