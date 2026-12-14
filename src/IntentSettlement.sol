// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";

interface IZkProofVerifier {
    function verifyProof(bytes32 requestHash, bytes calldata proof, bytes calldata publicInputs) external view returns (bool);
}

/// @title 415 Protocol - Stage 1 Intent & zkTLS Settlement MVA
/// @notice Escrows stablecoin micro-bounties for autonomous AI agents with daily spending guardrails.
contract IntentSettlement is ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct AgentGuardrail {
        address owner;
        uint256 dailyLimit;
        uint256 spentToday;
        uint256 lastResetTimestamp;
        uint64 expiry;
        bool active;
    }

    struct Intent {
        address agent;
        address stablecoin;
        uint256 maxFee;
        bytes32 requestHash; // Commitment to target API endpoint + expected schema
        uint64 deadline;
        bool settled;
        bool refunded;
    }

    IZkProofVerifier public verifier;
    mapping(address => AgentGuardrail) public agentGuardrails;
    mapping(bytes32 => Intent) public intents;
    uint256 public nonce;

    event GuardrailConfigured(address indexed owner, address indexed agent, uint256 dailyLimit, uint64 expiry);
    event IntentCreated(bytes32 indexed intentId, address indexed agent, address stablecoin, uint256 maxFee, bytes32 requestHash);
    event IntentSettled(bytes32 indexed intentId, address indexed solver, uint256 payout);
    event IntentRefunded(bytes32 indexed intentId, address indexed agent, uint256 amount);

    constructor(address _verifier) {
        verifier = IZkProofVerifier(_verifier);
    }

    /// @notice Human owner configures spending guardrails for an autonomous AI agent session key.
    function configureAgent(address agent, uint256 dailyLimit, uint64 expiry) external {
        require(agent != address(0), "Invalid agent");
        require(expiry > block.timestamp, "Expiry in past");

        agentGuardrails[agent] = AgentGuardrail({
            owner: msg.sender,
            dailyLimit: dailyLimit,
            spentToday: 0,
            lastResetTimestamp: block.timestamp,
            expiry: expiry,
            active: true
        });

        emit GuardrailConfigured(msg.sender, agent, dailyLimit, expiry);
    }

    /// @notice AI agent posts an outcome-driven intent backed by stablecoin escrow.
    function createIntent(
        address stablecoin,
        uint256 maxFee,
        bytes32 requestHash,
        uint64 durationSeconds
    ) external nonReentrant returns (bytes32 intentId) {
        AgentGuardrail storage g = agentGuardrails[msg.sender];
        require(g.active && block.timestamp <= g.expiry, "Agent unauthorized or expired");
        require(maxFee > 0 && durationSeconds > 0, "Invalid params");

        if (block.timestamp >= g.lastResetTimestamp + 1 days) {
            g.spentToday = 0;
            g.lastResetTimestamp = block.timestamp;
        }
        require(g.spentToday + maxFee <= g.dailyLimit, "Daily guardrail exceeded");
        g.spentToday += maxFee;

        intentId = keccak256(abi.encodePacked(msg.sender, requestHash, nonce++, block.chainid));
        intents[intentId] = Intent({
            agent: msg.sender,
            stablecoin: stablecoin,
            maxFee: maxFee,
            requestHash: requestHash,
            deadline: uint64(block.timestamp) + durationSeconds,
            settled: false,
            refunded: false
        });

        IERC20(stablecoin).safeTransferFrom(msg.sender, address(this), maxFee);
        emit IntentCreated(intentId, msg.sender, stablecoin, maxFee, requestHash);
    }

    /// @notice Off-chain solver fulfills the intent by submitting a valid zkTLS / zkSTARK proof.
    function settleIntent(
        bytes32 intentId,
        bytes calldata proof,
        bytes calldata publicInputs
    ) external nonReentrant {
        Intent storage intent = intents[intentId];
        require(intent.agent != address(0), "Intent not found");
        require(!intent.settled && !intent.refunded, "Already finalized");
        require(block.timestamp <= intent.deadline, "Intent expired");

        bool valid = verifier.verifyProof(intent.requestHash, proof, publicInputs);
        require(valid, "Invalid ZK/zkTLS proof");

        intent.settled = true;
        IERC20(intent.stablecoin).safeTransfer(msg.sender, intent.maxFee);

        emit IntentSettled(intentId, msg.sender, intent.maxFee);
    }

    /// @notice Refunds locked stablecoins to the agent if no solver fulfilled the intent before deadline.
    function refundExpiredIntent(bytes32 intentId) external nonReentrant {
        Intent storage intent = intents[intentId];
        require(intent.agent != address(0), "Intent not found");
        require(!intent.settled && !intent.refunded, "Already finalized");
        require(block.timestamp > intent.deadline, "Not expired yet");

        intent.refunded = true;
        IERC20(intent.stablecoin).safeTransfer(intent.agent, intent.maxFee);

        emit IntentRefunded(intentId, intent.agent, intent.maxFee);
    }
}
