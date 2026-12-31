export type Config = {
  rpcUrl: string;
  chainId: number;
  port: number;
  registry?: `0x${string}`;
  factory?: `0x${string}`;
  executor?: `0x${string}`;
  usdt: `0x${string}`;
  relayerKey?: `0x${string}`;
  startBlock: bigint;
  pollMs: number;
  blockSpan: bigint;
  retries: number;
  retryMs: number;
  dataDir: string;
  explorerTxUrl: string;
  precompile: `0x${string}`;
  precompileRpcUrl: string;
};

function addr(name: string, required = false): `0x${string}` | undefined {
  const v = process.env[name]?.trim();
  if (!v) {
    if (required) throw new Error(`missing ${name}`);
    return undefined;
  }
  if (!/^0x[0-9a-fA-F]{40}$/.test(v)) throw new Error(`invalid ${name}`);
  return v as `0x${string}`;
}

export function loadConfig(): Config {
  const chainId = Number(process.env.CHAIN_ID || "196");
  return {
    rpcUrl: process.env.XLAYER_RPC_URL || "https://rpc.xlayer.tech",
    chainId,
    port: Number(process.env.PORT || "8787"),
    registry: addr("REGISTRY_ADDRESS"),
    factory: addr("FACTORY_ADDRESS"),
    executor: addr("EXECUTOR_ADDRESS"),
    usdt: (addr("USDT_ADDRESS") ||
      "0x779Ded0c9e1022225f8E0630b35a9b54bE713736") as `0x${string}`,
    relayerKey: process.env.RELAYER_PRIVATE_KEY?.trim()
      ? (process.env.RELAYER_PRIVATE_KEY.trim() as `0x${string}`)
      : undefined,
    startBlock: BigInt(process.env.START_BLOCK || "0"),
    pollMs: Number(process.env.INDEX_POLL_MS || "4000"),
    blockSpan: BigInt(process.env.INDEX_BLOCK_SPAN || "2000"),
    retries: Number(process.env.RELAY_RETRIES || "3"),
    retryMs: Number(process.env.RELAY_RETRY_MS || "1500"),
    dataDir: process.env.DATA_DIR || "./data",
    explorerTxUrl: process.env.EXPLORER_TX_URL || "https://www.oklink.com/xlayer/tx/",
    precompile: (process.env.ML_DSA_PRECOMPILE ||
      "0x786C617965720000000000000000000000000100") as `0x${string}`,
    precompileRpcUrl:
      process.env.PRECOMPILE_RPC_URL || process.env.XLAYER_RPC_URL || "https://rpc.xlayer.tech",
  };
}

export function contractsReady(cfg: Config): boolean {
  return Boolean(cfg.registry && cfg.factory && cfg.executor);
}
