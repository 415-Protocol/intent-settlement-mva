// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IntentSettlement, IZkProofVerifier} from "../src/IntentSettlement.sol";
import {ERC20} from "openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";

contract LocalUSDC is ERC20 {
    constructor() ERC20("Local USDC", "USDC") {}
    function decimals() public pure override returns (uint8) { return 6; }
    function mint(address to, uint256 amount) external { _mint(to, amount); }
}

contract LocalZkVerifier is IZkProofVerifier {
    function verifyProof(bytes32, bytes calldata proof, bytes calldata) external pure returns (bool) {
        return proof.length > 0;
    }
}

contract LocalDemoScript is Script {
    function run() external {
        // Anvil default Account #0 (Owner/Deployer) & Account #1 (AI Agent)
        uint256 deployerKey = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
        address agent = 0x70997970C51812dc3A010C7d01b50e0d17dc79C8;

        vm.startBroadcast(deployerKey);

        LocalUSDC usdc = new LocalUSDC();
        LocalZkVerifier verifier = new LocalZkVerifier();
        IntentSettlement settlement = new IntentSettlement(address(verifier));

        // Mint 100 USDC to the AI Agent and set a $5/day guardrail
        usdc.mint(agent, 100e6);
        settlement.configureAgent(agent, 5e6, uint64(block.timestamp + 7 days));

        vm.stopBroadcast();

        console.log("USDC_ADDRESS=", address(usdc));
        console.log("SETTLEMENT_ADDRESS=", address(settlement));
    }
}
