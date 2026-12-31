#!/usr/bin/env node
/**
 * Tail caller CLI.
 *
 *   npx tsx src/cli.ts keygen --out caller-key.json
 *   npx tsx src/cli.ts sign --key caller-key.json --signal signal.json --out signed.json
 *   npx tsx src/cli.ts submit --signed signed.json --vault 0x... --executor 0x... --rpc ... --private-key 0x...
 *
 * The executor only pays gas. Vault funds move only if the ML-DSA-65 signature verifies on-chain.
 */
import { readFileSync, writeFileSync } from "node:fs";
import {
  generate,
  getPublicKey,
  keygenFromSeed,
  sign,
  toHex,
  fromHex,
  verify,
} from "xlayer-pqc/ml-dsa";
import {
  createPublicClient,
  createWalletClient,
  encodeAbiParameters,
  http,
  keccak256,
  type Hex,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";

const SIGNAL_TYPEHASH = keccak256(
  new TextEncoder().encode(
    "TailTradeSignal(address caller,uint256 nonce,address tokenIn,address tokenOut,uint16 sizeBps,uint64 deadline,uint256 chainId)",
  ),
);

type Signal = {
  caller: Hex;
  nonce: string;
  tokenIn: Hex;
  tokenOut: Hex;
  sizeBps: number;
  deadline: string;
  chainId: string;
};

function arg(name: string, fallback?: string): string {
  const i = process.argv.indexOf(`--${name}`);
  if (i >= 0 && process.argv[i + 1]) return process.argv[i + 1];
  if (fallback !== undefined) return fallback;
  throw new Error(`missing --${name}`);
}

function digest(signal: Signal): Hex {
  return keccak256(
    encodeAbiParameters(
      [
        { type: "bytes32" },
        { type: "address" },
        { type: "uint256" },
        { type: "address" },
        { type: "address" },
        { type: "uint16" },
        { type: "uint64" },
        { type: "uint256" },
      ],
      [
        SIGNAL_TYPEHASH,
        signal.caller,
        BigInt(signal.nonce),
        signal.tokenIn,
        signal.tokenOut,
        signal.sizeBps,
        BigInt(signal.deadline),
        BigInt(signal.chainId),
      ],
    ),
  );
}

function hexToBytes(hex: string): Uint8Array {
  return fromHex(hex.startsWith("0x") ? hex : `0x${hex}`);
}

async function keygen() {
  const out = arg("out", "caller-key.json");
  const seedHex = process.env.MLDSA_SEED;
  const pair = seedHex ? keygenFromSeed(hexToBytes(seedHex)) : generate();
  const body = {
    publicKey: toHex(pair.publicKey),
    secretKey: toHex(pair.secretKey),
  };
  writeFileSync(out, JSON.stringify(body, null, 2));
  pair.secretKey.fill(0);
  console.log(`wrote ${out}`);
  console.log(`publicKey bytes: ${pair.publicKey.length}`);
}

async function signSignal() {
  const key = JSON.parse(readFileSync(arg("key"), "utf8"));
  const signal = JSON.parse(readFileSync(arg("signal"), "utf8")) as Signal;
  const secretKey = hexToBytes(key.secretKey);
  const publicKey = hexToBytes(key.publicKey);
  const derived = getPublicKey(secretKey);
  if (toHex(derived) !== toHex(publicKey)) throw new Error("public key mismatch");

  const msg = hexToBytes(digest(signal));
  const signature = sign(secretKey, msg);
  secretKey.fill(0);
  if (!verify(publicKey, msg, signature)) throw new Error("local verify failed");

  const out = arg("out", "signed.json");
  writeFileSync(
    out,
    JSON.stringify(
      {
        signal,
        digest: digest(signal),
        publicKey: toHex(publicKey),
        signature: toHex(signature),
      },
      null,
      2,
    ),
  );
  console.log(`wrote ${out}`);
  console.log(`digest ${digest(signal)}`);
}

const vaultAbi = [
  {
    type: "function",
    name: "execute",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "signal",
        type: "tuple",
        components: [
          { name: "caller", type: "address" },
          { name: "nonce", type: "uint256" },
          { name: "tokenIn", type: "address" },
          { name: "tokenOut", type: "address" },
          { name: "sizeBps", type: "uint16" },
          { name: "deadline", type: "uint64" },
          { name: "chainId", type: "uint256" },
        ],
      },
      { name: "publicKey", type: "bytes" },
      { name: "signature", type: "bytes" },
    ],
    outputs: [],
  },
] as const;

const executorAbi = [
  {
    type: "function",
    name: "execute",
    stateMutability: "nonpayable",
    inputs: [
      { name: "vault", type: "address" },
      {
        name: "signal",
        type: "tuple",
        components: [
          { name: "caller", type: "address" },
          { name: "nonce", type: "uint256" },
          { name: "tokenIn", type: "address" },
          { name: "tokenOut", type: "address" },
          { name: "sizeBps", type: "uint16" },
          { name: "deadline", type: "uint64" },
          { name: "chainId", type: "uint256" },
        ],
      },
      { name: "publicKey", type: "bytes" },
      { name: "signature", type: "bytes" },
    ],
    outputs: [],
  },
] as const;

async function submit() {
  const signed = JSON.parse(readFileSync(arg("signed"), "utf8"));
  const rpc = arg("rpc", process.env.XLAYER_RPC_URL || "https://rpc.xlayer.tech");
  const pk = arg("private-key", process.env.RELAYER_PRIVATE_KEY || "");
  if (!pk) throw new Error("missing --private-key or RELAYER_PRIVATE_KEY");
  const account = privateKeyToAccount(pk as Hex);
  const chain = {
    id: 196,
    name: "X Layer",
    nativeCurrency: { name: "OKB", symbol: "OKB", decimals: 18 },
    rpcUrls: { default: { http: [rpc] } },
  };
  const wallet = createWalletClient({ account, chain, transport: http(rpc) });
  const publicClient = createPublicClient({ chain, transport: http(rpc) });

  const signal = signed.signal as Signal;
  const tuple = {
    caller: signal.caller,
    nonce: BigInt(signal.nonce),
    tokenIn: signal.tokenIn,
    tokenOut: signal.tokenOut,
    sizeBps: signal.sizeBps,
    deadline: BigInt(signal.deadline),
    chainId: BigInt(signal.chainId),
  };

  const executor = process.argv.includes("--executor") ? (arg("executor") as Hex) : undefined;
  const vault = arg("vault") as Hex;

  const hash = executor
    ? await wallet.writeContract({
        address: executor,
        abi: executorAbi,
        functionName: "execute",
        args: [vault, tuple, signed.publicKey, signed.signature],
      })
    : await wallet.writeContract({
        address: vault,
        abi: vaultAbi,
        functionName: "execute",
        args: [tuple, signed.publicKey, signed.signature],
      });

  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  console.log(`tx ${hash} status ${receipt.status}`);
}

const cmd = process.argv[2];
if (cmd === "keygen") await keygen();
else if (cmd === "sign") await signSignal();
else if (cmd === "submit") await submit();
else {
  console.log("usage: keygen | sign | submit");
  process.exit(1);
}
