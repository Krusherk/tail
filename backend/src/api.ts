import { createServer, type IncomingMessage, type ServerResponse } from "node:http";
import type { Hex, PublicClient } from "viem";
import { erc20Abi, factoryAbi, registryAbi, vaultAbi } from "./abi.js";
import type { Config } from "./config.js";
import { contractsReady } from "./config.js";
import type { Indexer } from "./indexer.js";
import type { Relayer } from "./relayer.js";
import type { Store } from "./store.js";

function json(res: ServerResponse, status: number, body: unknown) {
  const data = JSON.stringify(body, (_, v) => (typeof v === "bigint" ? v.toString() : v));
  res.writeHead(status, {
    "content-type": "application/json",
    "access-control-allow-origin": "*",
  });
  res.end(data);
}

async function readBody(req: IncomingMessage): Promise<unknown> {
  const chunks: Buffer[] = [];
  for await (const chunk of req) chunks.push(chunk as Buffer);
  if (chunks.length === 0) return {};
  return JSON.parse(Buffer.concat(chunks).toString("utf8"));
}

function requireContracts(cfg: Config, res: ServerResponse): boolean {
  if (contractsReady(cfg)) return true;
  json(res, 503, {
    error: "contracts are not configured",
    detail: "Set REGISTRY_ADDRESS, FACTORY_ADDRESS, and EXECUTOR_ADDRESS. No placeholder data is served.",
  });
  return false;
}

export class Api {
  constructor(
    private readonly cfg: Config,
    private readonly client: PublicClient,
    private readonly store: Store,
    private readonly indexer: Indexer,
    private readonly relayer: Relayer,
  ) {}

  listen() {
    const server = createServer((req, res) => {
      this.handle(req, res).catch((err) => {
        const status = typeof err?.status === "number" ? err.status : 500;
        json(res, status, { error: err instanceof Error ? err.message : String(err) });
      });
    });
    server.listen(this.cfg.port, () => {
      console.log(`tail backend listening on ${this.cfg.port}`);
    });
    return server;
  }

  private async handle(req: IncomingMessage, res: ServerResponse) {
    const url = new URL(req.url || "/", `http://127.0.0.1:${this.cfg.port}`);
    if (req.method === "OPTIONS") {
      res.writeHead(204, {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET,POST,OPTIONS",
        "access-control-allow-headers": "content-type",
      });
      res.end();
      return;
    }

    if (req.method === "GET" && url.pathname === "/health") {
      const block = await this.client.getBlockNumber();
      json(res, 200, {
        ok: true,
        chainId: this.cfg.chainId,
        block: block.toString(),
        contractsConfigured: contractsReady(cfgReady(this.cfg)),
        indexedBlock: this.store.data.lastBlock,
      });
      return;
    }

    if (req.method === "POST" && url.pathname === "/signals") {
      if (!requireContracts(this.cfg, res)) return;
      const body = (await readBody(req)) as {
        signal: Record<string, unknown>;
        publicKey: string;
        signature: string;
      };
      const result = await this.relayer.relay(body);
      json(res, 200, result);
      return;
    }

    if (req.method === "GET" && url.pathname === "/callers") {
      if (!requireContracts(this.cfg, res)) return;
      const callers = await Promise.all(
        Object.keys(this.store.data.callers).map((c) => this.callerView(c as Hex)),
      );
      json(res, 200, { callers });
      return;
    }

    const callerMatch = url.pathname.match(/^\/callers\/(0x[0-9a-fA-F]{40})$/);
    if (req.method === "GET" && callerMatch) {
      if (!requireContracts(this.cfg, res)) return;
      json(res, 200, await this.callerView(callerMatch[1] as Hex));
      return;
    }

    const vaultMatch = url.pathname.match(/^\/vaults\/(0x[0-9a-fA-F]{40})$/);
    if (req.method === "GET" && vaultMatch) {
      if (!requireContracts(this.cfg, res)) return;
      json(res, 200, await this.vaultView(vaultMatch[1] as Hex));
      return;
    }

    const followerMatch = url.pathname.match(/^\/followers\/(0x[0-9a-fA-F]{40})$/);
    if (req.method === "GET" && followerMatch) {
      if (!requireContracts(this.cfg, res)) return;
      const vault = await this.client.readContract({
        address: this.cfg.factory!,
        abi: factoryAbi,
        functionName: "vaultOf",
        args: [followerMatch[1] as Hex],
      });
      if (vault === "0x0000000000000000000000000000000000000000") {
        json(res, 404, { error: "follower has no active vault" });
        return;
      }
      json(res, 200, await this.vaultView(vault));
      return;
    }

    if (req.method === "GET" && url.pathname === "/trades") {
      if (!requireContracts(this.cfg, res)) return;
      const limit = Math.min(Number(url.searchParams.get("limit") || "50"), 200);
      json(res, 200, { trades: this.store.data.trades.slice(0, limit) });
      return;
    }

    if (req.method === "POST" && url.pathname === "/index") {
      if (!requireContracts(this.cfg, res)) return;
      json(res, 200, await this.indexer.syncOnce());
      return;
    }

    json(res, 404, { error: "not found" });
  }

  private async callerView(caller: Hex) {
    const [pkHash, bond, followerCount, registered] = await this.client.readContract({
      address: this.cfg.registry!,
      abi: registryAbi,
      functionName: "callers",
      args: [caller],
    });
    const vaults = await this.client.readContract({
      address: this.cfg.factory!,
      abi: factoryAbi,
      functionName: "vaultsByCaller",
      args: [caller],
    });
    const vaultViews = await Promise.all(vaults.map((v) => this.vaultView(v)));
    const totalDeposited = vaultViews.reduce((s, v) => s + BigInt(v.totalDeposited), 0n);
    const pnl = vaultViews.reduce((s, v) => s + BigInt(v.pnl), 0n);
    const feesPaid = vaultViews.reduce(
      (s, v) => s + BigInt(v.feesCaller) + BigInt(v.feesProtocol),
      0n,
    );
    return {
      caller: caller.toLowerCase(),
      registered,
      pkHash,
      bond: bond.toString(),
      followerCount: followerCount.toString(),
      totalDeposited: totalDeposited.toString(),
      pnl: pnl.toString(),
      feesPaid: feesPaid.toString(),
      vaults: vaultViews,
    };
  }

  private async vaultView(vault: Hex) {
    const [follower, caller, copying, costBasis, highWaterMark, lastNonce, usdtBal] =
      await Promise.all([
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "follower" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "caller" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "copying" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "costBasis" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "highWaterMark" }),
        this.client.readContract({ address: vault, abi: vaultAbi, functionName: "lastNonce" }),
        this.client.readContract({
          address: this.cfg.usdt,
          abi: erc20Abi,
          functionName: "balanceOf",
          args: [vault],
        }),
      ]);

    const nav = await this.client.simulateContract({
      address: vault,
      abi: vaultAbi,
      functionName: "navUsdt",
    });

    const indexed = this.store.data.vaults[vault.toLowerCase()];
    const totalDeposited = BigInt(indexed?.deposited || "0");
    const withdrawn = BigInt(indexed?.withdrawn || "0");
    const feesCaller = BigInt(indexed?.feesCaller || "0");
    const feesProtocol = BigInt(indexed?.feesProtocol || "0");
    const navNow = nav.result;
    const pnl = navNow + withdrawn + feesCaller + feesProtocol - totalDeposited;

    return {
      vault: vault.toLowerCase(),
      follower: follower.toLowerCase(),
      caller: caller.toLowerCase(),
      copying,
      lastNonce: lastNonce.toString(),
      costBasis: costBasis.toString(),
      highWaterMark: highWaterMark.toString(),
      usdtBalance: usdtBal.toString(),
      nav: navNow.toString(),
      balance: navNow.toString(),
      totalDeposited: totalDeposited.toString(),
      withdrawn: withdrawn.toString(),
      feesCaller: feesCaller.toString(),
      feesProtocol: feesProtocol.toString(),
      feesPaid: (feesCaller + feesProtocol).toString(),
      lossCovered: indexed?.lossCovered || "0",
      pnl: pnl.toString(),
      indexed: Boolean(indexed),
    };
  }
}

function cfgReady(cfg: Config) {
  return cfg;
}
