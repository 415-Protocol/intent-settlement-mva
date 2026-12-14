// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {IntentSettlement, IZkProofVerifier} from "../src/IntentSettlement.sol";
import {ERC20} from "openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USDC", "USDC") {}
    function decimals() public pure override returns (uint8) { return 6; }
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

contract MockZkVerifier is IZkProofVerifier {
    function verifyProof(bytes32, bytes calldata proof, bytes calldata) external pure returns (bool) {
        return proof.length > 0;
    }
}

contract IntentSettlementTest is Test {
    IntentSettlement settlement;
    MockUSDC usdc;
    MockZkVerifier verifier;

    address owner = address(0x1);
    address agent = address(0x2);
    address solver = address(0x3);

    function setUp() public {
        usdc = new MockUSDC();
        verifier = new MockZkVerifier();
        settlement = new IntentSettlement(address(verifier));

        usdc.mint(agent, 100e6); // 100 USDC
        vm.prank(agent);
        usdc.approve(address(settlement), type(uint256).max);
    }

    function testSubCentIntentSettlement() public {
        vm.prank(owner);
        settlement.configureAgent(agent, 5e6, uint64(block.timestamp + 7 days)); // $5/day guardrail

        bytes32 reqHash = keccak256("GET https://api.market");
        vm.prank(agent);
        bytes32 intentId = settlement.createIntent(address(usdc), 2000, reqHash, 60); // 0.002 USDC

        vm.prank(solver);
        settlement.settleIntent(intentId, hex"deadbeef", hex"01");

        assertEq(usdc.balanceOf(solver), 2000);
    }

    function testGuardrailBlocksOverspending() public {
        vm.prank(owner);
        settlement.configureAgent(agent, 5000, uint64(block.timestamp + 1 days)); // $0.005 daily cap

        vm.prank(agent);
        vm.expectRevert("Daily guardrail exceeded");
        settlement.createIntent(address(usdc), 6000, keccak256("API"), 60);
    }

    function testExpiredIntentRefund() public {
        vm.prank(owner);
        settlement.configureAgent(agent, 5e6, uint64(block.timestamp + 1 days));

        vm.prank(agent);
        bytes32 intentId = settlement.createIntent(address(usdc), 2000, keccak256("API"), 30);

        vm.warp(block.timestamp + 31);
        settlement.refundExpiredIntent(intentId);

        assertEq(usdc.balanceOf(agent), 100e6);
    }
}
