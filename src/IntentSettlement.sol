// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {SafeCast} from "openzeppelin-contracts/contracts/utils/math/SafeCast.sol";
import {ReentrancyGuard} from "openzeppelin-contracts/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "openzeppelin-contracts/contracts/access/Ownable.sol";

interface IZkProofVerifier {
    function verifyProof(bytes32 bindingHash, bytes calldata proof, bytes calldata publicInputs) external view returns (bool);
}

contract IntentSettlement is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;
    using SafeCast for uint256;

    struct AgentGuardrail { address owner; uint256 dailyLimit; uint256 spentToday; uint256 lastReset; uint64 expiry; bool active; }
    struct Intent { address agent; address stablecoin; uint256 maxFee; bytes32 requestHash; uint64 deadline; bool settled; bool refunded; }

    IZkProofVerifier public verifier;
    mapping(address => bool) public allowedStablecoins;
    mapping(address => AgentGuardrail) public agentGuardrails;
    mapping(bytes32 => Intent) public intents;
    uint256 public nonce;

    event VerifierUpdated(address indexed oldVerifier, address indexed newVerifier);
    event StablecoinAllowlisted(address indexed token, bool allowed);
    event GuardrailConfigured(address indexed owner, address indexed agent, uint256 dailyLimit, uint64 expiry);
    event AgentRevoked(address indexed owner, address indexed agent);
    event IntentCreated(bytes32 indexed intentId, address indexed agent, address stablecoin, uint256 maxFee, bytes32 requestHash);
    event IntentSettled(bytes32 indexed intentId, address indexed solver, uint256 payout);
    event IntentRefunded(bytes32 indexed intentId, address indexed agent, uint256 amount);

    constructor(address _verifier) Ownable(msg.sender) { require(_verifier != address(0)); verifier = IZkProofVerifier(_verifier); }

    function setVerifier(address _v) external onlyOwner {
        require(_v != address(0), "Invalid verifier");
        emit VerifierUpdated(address(verifier), _v);
        verifier = IZkProofVerifier(_v);
    }

    function setAllowedStablecoin(address t, bool ok) external onlyOwner {
        allowedStablecoins[t] = ok;
        emit StablecoinAllowlisted(t, ok);
    }

    function configureAgent(address agent, uint256 dailyLimit, uint64 expiry) external {
        // forge-lint: disable-next-line(block-timestamp)
        require(agent != address(0) && expiry > block.timestamp, "Invalid params");
        AgentGuardrail storage g = agentGuardrails[agent];
        require(g.owner == address(0) || g.owner == msg.sender, "Not owner");
        g.owner = msg.sender; g.dailyLimit = dailyLimit; g.expiry = expiry; g.active = true;
        if (g.lastReset == 0) g.lastReset = block.timestamp;
        emit GuardrailConfigured(msg.sender, agent, dailyLimit, expiry);
    }

    function revokeAgent(address agent) external {
        require(agentGuardrails[agent].owner == msg.sender, "Not owner");
        // forge-lint: disable-next-line(missing-events-access-control)
        agentGuardrails[agent].active = false;
        emit AgentRevoked(msg.sender, agent);
    }

    function createIntent(address token, uint256 maxFee, bytes32 reqHash, uint64 duration) external nonReentrant returns (bytes32 id) {
        require(allowedStablecoins[token], "Token not allowed");
        AgentGuardrail storage g = agentGuardrails[msg.sender];
        // forge-lint: disable-next-line(block-timestamp)
        require(g.active && block.timestamp <= g.expiry && maxFee > 0 && duration > 0, "Unauthorized");

        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp >= g.lastReset + 1 days) { g.spentToday = 0; g.lastReset = block.timestamp; }
        require(g.spentToday + maxFee <= g.dailyLimit, "Limit exceeded");
        g.spentToday += maxFee;

        uint256 beforeBal = IERC20(token).balanceOf(address(this));
        IERC20(token).safeTransferFrom(msg.sender, address(this), maxFee);
        require(IERC20(token).balanceOf(address(this)) - beforeBal >= maxFee, "Fee token unsupported");

        id = keccak256(abi.encodePacked(msg.sender, reqHash, nonce++, block.chainid));
        uint64 deadline = (block.timestamp + uint256(duration)).toUint64();
        intents[id] = Intent(msg.sender, token, maxFee, reqHash, deadline, false, false);
        emit IntentCreated(id, msg.sender, token, maxFee, reqHash);
    }

    function settleIntent(bytes32 id, bytes calldata proof, bytes calldata pubInputs) external nonReentrant {
        Intent storage it = intents[id];
        // forge-lint: disable-next-line(block-timestamp)
        require(it.agent != address(0) && !it.settled && !it.refunded && block.timestamp <= it.deadline, "Invalid intent");
        bytes32 bindHash = keccak256(abi.encodePacked(id, msg.sender, it.requestHash));
        require(verifier.verifyProof(bindHash, proof, pubInputs), "Bad proof");

        it.settled = true;
        IERC20(it.stablecoin).safeTransfer(msg.sender, it.maxFee);
        emit IntentSettled(id, msg.sender, it.maxFee);
    }

    function refundExpiredIntent(bytes32 id) external nonReentrant {
        Intent storage it = intents[id];
        // forge-lint: disable-next-line(block-timestamp)
        require(it.agent != address(0) && !it.settled && !it.refunded && block.timestamp > it.deadline, "Cannot refund");
        it.refunded = true;
        IERC20(it.stablecoin).safeTransfer(it.agent, it.maxFee);
        emit IntentRefunded(id, it.agent, it.maxFee);
    }
}
