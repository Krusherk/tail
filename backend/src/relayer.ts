import { keccak256, type Hex, type PublicClient, type WalletClient } from "viem";
import { executorAbi, factoryAbi, registryAbi, vaultAbi } from "./abi.js";
import type { Config } from "./config.js";
import { verifyOnchain } from "./chain.js";
import {
  encodePrecompileInput,
  parseSignal,
  signalDigest,
  verifyLocal,
  type TradeSignal,
} from "./signal.js";

export type RelayResult = {
  caller: string;
  nonce: string;
  digest: string;
  submitted: Array<{ vault: string; txHash?: string; status: string; error?: string }>;
};

function sleep(ms: number) {
  return new Promise((r) => setTimeout(r, ms));
}

export class Relayer {
  constructor(
    private readonly cfg: Config,
    private readonly client: PublicClient,
    private readonly wallet?: WalletClient,
    private readonly precompile?: PublicClient,
  ) {}

  async relay(body: {
    signal: Record<string, unknown>;
    publicKey: string;
    signature: string;
  }): Promise<RelayResult> {
    if (!this.cfg.registry || !this.cfg.factory || !this.cfg.executor) {
      throw Object.assign(new Error("contract addresses are not configured"), { status: 503 });
    }
    if (!this.wallet?.account) {
      throw Object.assign(new Error("RELAYER_PRIVATE_KEY is not configured"), { status: 503 });
    }

    const signal = parseSignal(body.signal);
    if (signal.chainId !== BigInt(this.cfg.chainId)) {
      throw Object.assign(new Error("chainId mismatch"), { status: 400 });
    }
    const now = BigInt(Math.floor(Date.now() / 1000));
    if (signal.deadline < now) {
      throw Object.assign(new Error("signal expired"), { status: 400 });
    }

    const digest = signalDigest(signal);
    if (!verifyLocal(body.publicKey, body.signature, digest)) {
      throw Object.assign(new Error("invalid ML-DSA-65 signature"), { status: 400 });
    }

    const onchainOk = await verifyOnchain(
      this.precompile ?? this.client,
      this.cfg.precompile,
      encodePrecompileInput(body.publicKey, body.signature, digest),
    );
    if (!onchainOk) {
      throw Object.assign(new Error("precompile rejected signature"), { status: 400 });
    }

    const [pkHash, , , registered] = await this.client.readContract({
      address: this.cfg.registry,
      abi: registryAbi,
      functionName: "callers",
      args: [signal.caller],
    });
    if (!registered) throw Object.assign(new Error("caller is not registered"), { status: 400 });
    if (pkHash.toLowerCase() !== keccak256(body.publicKey as Hex).toLowerCase()) {
      throw Object.assign(new Error("public key does not match registry"), { status: 400 });
    }

    const vaults = await this.client.readContract({
      address: this.cfg.factory,
      abi: factoryAbi,
      functionName: "vaultsByCaller",
      args: [signal.caller],
    });

    const submitted: RelayResult["submitted"] = [];
    for (const vault of vaults) {
      const [copying, lastNonce, follower] = await Promise.all([
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "copying" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "lastNonce" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "follower" }),
      ]);
      const current = await this.client.readContract({
        address: this.cfg.factory,
        abi: factoryAbi,
        functionName: "vaultOf",
        args: [follower],
      });
      if (!copying || current.toLowerCase() !== vault.toLowerCase()) {
        submitted.push({ vault, status: "skipped", error: "vault inactive" });
        continue;
      }
      if (lastNonce >= signal.nonce) {
        submitted.push({ vault, status: "skipped", error: "nonce already used" });
        continue;
      }
      submitted.push(await this.submitVault(vault, signal, body.publicKey, body.signature));
    }

    return {
      caller: signal.caller,
      nonce: signal.nonce.toString(),
      digest,
      submitted,
    };
  }

  private async submitVault(
    vault: Hex,
    signal: TradeSignal,
    publicKey: string,
    signature: string,
  ): Promise<RelayResult["submitted"][number]> {
    let lastError = "unknown";
    for (let attempt = 1; attempt <= this.cfg.retries; attempt++) {
      try {
        const lastNonce = await this.client.readContract({
          address: vault,
          abi: vaultAbi,
          functionName: "lastNonce",
        });
        if (lastNonce >= signal.nonce) {
          return { vault, status: "skipped", error: "nonce already used" };
        }
        const hash = await this.wallet!.writeContract({
          account: this.wallet!.account!,
          chain: this.wallet!.chain,
          address: this.cfg.executor!,
          abi: executorAbi,
          functionName: "execute",
          args: [
            vault,
            {
              caller: signal.caller,
              nonce: signal.nonce,
              tokenIn: signal.tokenIn,
              tokenOut: signal.tokenOut,
              sizeBps: signal.sizeBps,
              deadline: signal.deadline,
              chainId: signal.chainId,
            },
            publicKey as Hex,
            signature as Hex,
          ],
        });
        const receipt = await this.client.waitForTransactionReceipt({ hash });
        if (receipt.status === "success") {
          return { vault, txHash: hash, status: "copied" };
        }
        lastError = `tx reverted ${hash}`;
      } catch (err) {
        lastError = err instanceof Error ? err.message : String(err);
      }
      if (attempt < this.cfg.retries) await sleep(this.cfg.retryMs);
    }
    return { vault, status: "failed", error: lastError };
  }
}
