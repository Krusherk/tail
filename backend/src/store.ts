import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export type TradeRow = {
  txHash: string;
  blockNumber: string;
  vault: string;
  caller: string;
  follower: string;
  nonce: string;
  tokenIn: string;
  tokenOut: string;
  amountIn: string;
  amountOut: string;
  explorerUrl: string;
};

export type VaultIndex = {
  vault: string;
  follower: string;
  caller: string;
  createdTx: string;
  createdBlock: string;
  deposited: string;
  withdrawn: string;
  feesCaller: string;
  feesProtocol: string;
  lossCovered: string;
  active: boolean;
};

export type CallerIndex = {
  caller: string;
  pkHash: string;
  registeredTx: string;
};

export type StoreData = {
  lastBlock: string;
  callers: Record<string, CallerIndex>;
  vaults: Record<string, VaultIndex>;
  trades: TradeRow[];
};

const empty = (): StoreData => ({
  lastBlock: "0",
  callers: {},
  vaults: {},
  trades: [],
});

export class Store {
  data: StoreData;
  private readonly file: string;

  constructor(dataDir: string) {
    mkdirSync(dataDir, { recursive: true });
    this.file = join(dataDir, "index.json");
    try {
      this.data = JSON.parse(readFileSync(this.file, "utf8")) as StoreData;
    } catch {
      this.data = empty();
    }
  }

  save() {
    writeFileSync(this.file, JSON.stringify(this.data, null, 2));
  }
}

export function add(a: string, b: bigint): string {
  return (BigInt(a) + b).toString();
}
