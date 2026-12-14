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

contract BoundVerifier is IZkProofVerifier {
    function verifyProof(bytes32 h, bytes calldata p, bytes calldata) external pure returns (bool) {
        return p.length == 32 && bytes32(p) == h;
    }
}

contract IntentSettlementTest is Test {
    IntentSettlement s; MockUSDC usdc; BoundVerifier v;
    address owner = address(0x1); address agent = address(0x2); address solver = address(0x3); address attacker = address(0x9);

    function setUp() public {
        usdc = new MockUSDC(); v = new BoundVerifier(); s = new IntentSettlement(address(v));
        s.setAllowedStablecoin(address(usdc), true);
        usdc.mint(agent, 1_000_000e6);
        vm.prank(agent); usdc.approve(address(s), type(uint256).max);
    }

    function _proof(bytes32 id, address sol, bytes32 req) internal pure returns (bytes memory) {
        return abi.encodePacked(keccak256(abi.encodePacked(id, sol, req)));
    }

    function testBoundSettlementAndAntiFrontRun() public {
        vm.prank(owner); s.configureAgent(agent, 5e6, uint64(block.timestamp + 7 days));
        bytes32 req = keccak256("ETH");
        vm.prank(agent); bytes32 id = s.createIntent(address(usdc), 2000, req, 60);

        bytes memory p = _proof(id, solver, req);
        vm.prank(attacker); vm.expectRevert("Bad proof"); s.settleIntent(id, p, hex"01");
        vm.prank(solver); s.settleIntent(id, p, hex"01");
        assertEq(usdc.balanceOf(solver), 2000);
    }

    function testGuardrailHijackAndRevoke() public {
        vm.prank(owner); s.configureAgent(agent, 5e6, uint64(block.timestamp + 7 days));
        vm.prank(attacker); vm.expectRevert("Not owner"); s.configureAgent(agent, 99e6, uint64(block.timestamp + 9 days));
        vm.prank(owner); s.revokeAgent(agent);
        vm.prank(agent); vm.expectRevert("Unauthorized"); s.createIntent(address(usdc), 1000, keccak256("X"), 60);
    }

    function testDoubleSettleAndRefund() public {
        vm.prank(owner); s.configureAgent(agent, 5e6, uint64(block.timestamp + 7 days));
        bytes32 req = keccak256("ETH");
        vm.prank(agent); bytes32 id = s.createIntent(address(usdc), 2000, req, 60);
        bytes memory p = _proof(id, solver, req);
        vm.prank(solver); s.settleIntent(id, p, hex"01");
        vm.prank(solver); vm.expectRevert("Invalid intent"); s.settleIntent(id, p, hex"01");
        vm.warp(block.timestamp + 61); vm.expectRevert("Cannot refund"); s.refundExpiredIntent(id);
    }

    function testFuzzGuardrail(uint256 limit, uint256 fee) public {
        limit = bound(limit, 1, 100_000e6); fee = bound(fee, 1, 200_000e6);
        vm.prank(owner); s.configureAgent(agent, limit, uint64(block.timestamp + 7 days));
        vm.prank(agent);
        if (fee > limit) vm.expectRevert("Limit exceeded");
        s.createIntent(address(usdc), fee, keccak256("F"), 60);
    }
}

contract FeeOnTransferToken is ERC20 {
    constructor() ERC20("Fee Token", "FEE") { _mint(msg.sender, 1_000_000e6); }
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 100; // 1% fee skim
            super._update(from, address(0xdead), fee);
            super._update(from, to, value - fee);
        } else {
            super._update(from, to, value);
        }
    }
}

contract AdversarialExtraTest is Test {
    IntentSettlement s; MockUSDC usdc; BoundVerifier v;
    address owner = address(0x1); address agent = address(0x2); address solver = address(0x3);

    function setUp() public {
        usdc = new MockUSDC(); v = new BoundVerifier(); s = new IntentSettlement(address(v));
        s.setAllowedStablecoin(address(usdc), true);
        usdc.mint(agent, 100e6);
        vm.prank(agent); usdc.approve(address(s), type(uint256).max);
        vm.prank(owner); s.configureAgent(agent, 50e6, uint64(block.timestamp + 7 days));
    }

    function testBlocksFeeOnTransferToken() public {
        vm.prank(agent); FeeOnTransferToken feeTok = new FeeOnTransferToken();
        s.setAllowedStablecoin(address(feeTok), true);
        vm.prank(agent); feeTok.approve(address(s), type(uint256).max);

        vm.prank(agent);
        vm.expectRevert("Fee token unsupported");
        s.createIntent(address(feeTok), 10_000, keccak256("FEE"), 60);
    }

    function testExactDeadlineBoundariesAndDonation() public {
        // Attacker donates 1 wei directly to contract before intent creation
        usdc.mint(address(s), 1);

        bytes32 req = keccak256("BOUNDARY");
        vm.prank(agent); bytes32 id = s.createIntent(address(usdc), 2000, req, 60);

        // At exact deadline (t + 60): refund must fail, settlement must still succeed
        vm.warp(block.timestamp + 60);
        vm.expectRevert("Cannot refund");
        s.refundExpiredIntent(id);

        bytes memory p = abi.encodePacked(keccak256(abi.encodePacked(id, solver, req)));
        vm.prank(solver);
        s.settleIntent(id, p, hex"01");
        assertEq(usdc.balanceOf(solver), 2000);
    }
}
