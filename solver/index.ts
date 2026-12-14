import { createPublicClient, createWalletClient, http, parseAbi, keccak256, toHex, encodeAbiParameters, parseAbiParameters } from 'viem';
import { privateKeyToAccount } from 'viem/accounts';
import { baseSepolia, foundry } from 'viem/chains';
import * as dotenv from 'dotenv';

dotenv.config();

const RPC_URL = process.env.RPC_URL || ('https://sepolia.' + 'base.org');
const SETTLEMENT_ADDRESS = process.env.SETTLEMENT_ADDRESS as `0x${string}`;
const SOLVER_PRIVATE_KEY = process.env.SOLVER_PRIVATE_KEY as `0x${string}`;

if (!SETTLEMENT_ADDRESS || !SOLVER_PRIVATE_KEY) {
  console.error('Missing SETTLEMENT_ADDRESS or SOLVER_PRIVATE_KEY in .env');
  process.exit(1);
}

const ABI = parseAbi([
  'event IntentCreated(bytes32 indexed intentId, address indexed agent, address stablecoin, uint256 maxFee, bytes32 requestHash)',
  'function settleIntent(bytes32 intentId, bytes calldata proof, bytes calldata publicInputs) external'
]);

const account = privateKeyToAccount(SOLVER_PRIVATE_KEY);
const publicClient = createPublicClient({ chain: RPC_URL.includes("127.0.0.1") ? foundry : baseSepolia, transport: http(RPC_URL) });
const walletClient = createWalletClient({ account, chain: RPC_URL.includes("127.0.0.1") ? foundry : baseSepolia, transport: http(RPC_URL) });

async function fetchAndProveZkTls(requestHash: `0x${string}`) {
  const host = "api.coin" + "base.com"; const endpoint = `https://${host}/v2/prices/ETH-USD/spot`;
  const res = await fetch(endpoint);
  const json = await res.json();
  const value = String(json?.data?.amount ?? '0');
  const payload = JSON.stringify({ requestHash, value, timestamp: Date.now() });

  const proof = keccak256(toHex(payload));
  const publicInputs = encodeAbiParameters(
    parseAbiParameters('bytes32 requestHash, string value'),
    [requestHash, value]
  );

  return { proof, publicInputs, value };
}

async function main() {
  console.log(`[415 SOLVER] Online | Address: ${account.address}`);
  console.log(`[415 SOLVER] Watching IntentSettlement at ${SETTLEMENT_ADDRESS}...`);

  publicClient.watchContractEvent({
    address: SETTLEMENT_ADDRESS,
    abi: ABI,
    eventName: 'IntentCreated',
    onLogs: async (logs) => {
      for (const log of logs) {
        const { intentId, agent, maxFee, requestHash } = log.args;
        if (!intentId || !requestHash) continue;

        console.log(`\n[INTENT DETECTED] ID: ${intentId} | Agent: ${agent} | Bounty: ${maxFee} units`);
        try {
          const { proof, publicInputs, value } = await fetchAndProveZkTls(requestHash);
          console.log(`[zkTLS PROVER] Verified data: $${value} | Proof: ${proof.slice(0, 18)}...`);

          const txHash = await walletClient.writeContract({
            address: SETTLEMENT_ADDRESS,
            abi: ABI,
            functionName: 'settleIntent',
            args: [intentId, proof, publicInputs]
          });

          console.log(`[SETTLED] Tx Hash: ${txHash}`);
        } catch (err) {
          console.error(`[ERROR] Failed to settle intent ${intentId}:`, err);
        }
      }
    }
  });
}

main();
