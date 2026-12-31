import { parseEventLogs, type Hex, type PublicClient } from "viem";
import { factoryAbi, registryAbi, vaultAbi } from "./abi.js";
import type { Config } from "./config.js";
import { add, type Store } from "./store.js";

export class Indexer {
  constructor(
    private readonly cfg: Config,
    private readonly client: PublicClient,
    private readonly store: Store,
  ) {}

  explorer(tx: string): string {
    return `${this.cfg.explorerTxUrl}${tx}`;
  }

  async syncOnce(): Promise<{ from: string; to: string; logs: number }> {
    if (!this.cfg.registry || !this.cfg.factory) {
      throw new Error("REGISTRY_ADDRESS and FACTORY_ADDRESS are required to index");
    }
    const head = await this.client.getBlockNumber();
    let from = BigInt(this.store.data.lastBlock);
    if (from === 0n) from = this.cfg.startBlock;
    else from = from + 1n;
    if (from > head) return { from: head.toString(), to: head.toString(), logs: 0 };

    let processed = 0;
    while (from <= head) {
      const to = from + this.cfg.blockSpan - 1n > head ? head : from + this.cfg.blockSpan - 1n;
      processed += await this.scanRange(from, to);
      this.store.data.lastBlock = to.toString();
      this.store.save();
      from = to + 1n;
    }
    return { from: this.store.data.lastBlock, to: head.toString(), logs: processed };
  }

  private async scanRange(from: bigint, to: bigint): Promise<number> {
    const registry = this.cfg.registry!;
    const factory = this.cfg.factory!;
    const [regLogs, facLogs] = await Promise.all([
      this.client.getLogs({ address: registry, fromBlock: from, toBlock: to }),
      this.client.getLogs({ address: factory, fromBlock: from, toBlock: to }),
    ]);

    const registered = parseEventLogs({ abi: registryAbi, logs: regLogs });
    for (const log of registered) {
      if (log.eventName !== "CallerRegistered") continue;
      const caller = log.args.caller!.toLowerCase();
      this.store.data.callers[caller] = {
        caller,
        pkHash: log.args.pkHash!,
        registeredTx: log.transactionHash!,
      };
    }

    const created = parseEventLogs({ abi: factoryAbi, logs: facLogs });
    for (const log of created) {
      if (log.eventName !== "VaultCreated") continue;
      const vault = log.args.vault!.toLowerCase();
      this.store.data.vaults[vault] = {
        vault,
        follower: log.args.follower!.toLowerCase(),
        caller: log.args.caller!.toLowerCase(),
        createdTx: log.transactionHash!,
        createdBlock: log.blockNumber!.toString(),
        deposited: this.store.data.vaults[vault]?.deposited || "0",
        withdrawn: this.store.data.vaults[vault]?.withdrawn || "0",
        feesCaller: this.store.data.vaults[vault]?.feesCaller || "0",
        feesProtocol: this.store.data.vaults[vault]?.feesProtocol || "0",
        lossCovered: this.store.data.vaults[vault]?.lossCovered || "0",
        active: true,
      };
    }

    const vaultAddrs = Object.keys(this.store.data.vaults) as Hex[];
    let vaultLogCount = 0;
    for (const vault of vaultAddrs) {
      const meta = this.store.data.vaults[vault.toLowerCase()];
      const logs = await this.client.getLogs({ address: vault, fromBlock: from, toBlock: to });
      vaultLogCount += logs.length;
      const parsed = parseEventLogs({ abi: vaultAbi, logs });
      for (const log of parsed) {
        if (log.eventName === "Deposited") {
          meta.deposited = add(meta.deposited, log.args.amount!);
        } else if (log.eventName === "Withdrawn") {
          meta.withdrawn = add(meta.withdrawn, log.args.amount!);
          meta.feesCaller = add(meta.feesCaller, log.args.feeCaller!);
          meta.feesProtocol = add(meta.feesProtocol, log.args.feeProtocol!);
        } else if (log.eventName === "Settled") {
          meta.feesCaller = add(meta.feesCaller, log.args.feeCaller!);
          meta.feesProtocol = add(meta.feesProtocol, log.args.feeProtocol!);
          meta.lossCovered = add(meta.lossCovered, log.args.lossPaid!);
        } else if (log.eventName === "Unfollowed") {
          meta.withdrawn = add(meta.withdrawn, log.args.paidToFollower!);
          meta.feesCaller = add(meta.feesCaller, log.args.feeCaller!);
          meta.feesProtocol = add(meta.feesProtocol, log.args.feeProtocol!);
          meta.lossCovered = add(meta.lossCovered, log.args.lossPaid!);
          meta.active = false;
        } else if (log.eventName === "Copied") {
          const tx = log.transactionHash!;
          if (!this.store.data.trades.some((t) => t.txHash === tx && t.vault === vault.toLowerCase())) {
            this.store.data.trades.push({
              txHash: tx,
              blockNumber: log.blockNumber!.toString(),
              vault: vault.toLowerCase(),
              caller: meta.caller,
              follower: meta.follower,
              nonce: log.args.nonce!.toString(),
              tokenIn: log.args.tokenIn!,
              tokenOut: log.args.tokenOut!,
              amountIn: log.args.amountIn!.toString(),
              amountOut: log.args.amountOut!.toString(),
              explorerUrl: this.explorer(tx),
            });
          }
        }
      }
    }

    this.store.data.trades.sort((a, b) => Number(BigInt(b.blockNumber) - BigInt(a.blockNumber)));
    return regLogs.length + facLogs.length + vaultLogCount;
  }
}
