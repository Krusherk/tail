import {
  createPublicClient,
  createWalletClient,
  http,
  keccak256,
  type Hex,
  type PublicClient,
  type WalletClient,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import type { Config } from "./config.js";

export function makeChain(cfg: Config) {
  return {
    id: cfg.chainId,
    name: cfg.chainId === 196 ? "X Layer" : `chain-${cfg.chainId}`,
    nativeCurrency: { name: "OKB", symbol: "OKB", decimals: 18 },
    rpcUrls: { default: { http: [cfg.rpcUrl] } },
  };
}

export function publicClient(cfg: Config): PublicClient {
  return createPublicClient({ chain: makeChain(cfg), transport: http(cfg.rpcUrl) });
}

export function precompileClient(cfg: Config): PublicClient {
  return createPublicClient({
    chain: {
      id: 196,
      name: "X Layer",
      nativeCurrency: { name: "OKB", symbol: "OKB", decimals: 18 },
      rpcUrls: { default: { http: [cfg.precompileRpcUrl] } },
    },
    transport: http(cfg.precompileRpcUrl),
  });
}

export function walletClient(cfg: Config): WalletClient | undefined {
  if (!cfg.relayerKey) return undefined;
  const account = privateKeyToAccount(cfg.relayerKey);
  return createWalletClient({ account, chain: makeChain(cfg), transport: http(cfg.rpcUrl) });
}

export function pkHash(publicKeyHex: string): Hex {
  return keccak256(publicKeyHex as Hex);
}

export async function verifyOnchain(
  client: PublicClient,
  precompile: Hex,
  input: Hex,
): Promise<boolean> {
  const result = await client.call({ to: precompile, data: input });
  if (!result.data || result.data === "0x") return false;
  return BigInt(result.data) === 1n;
}
