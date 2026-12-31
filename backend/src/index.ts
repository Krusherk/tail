import { loadConfig, contractsReady } from "./config.js";
import { precompileClient, publicClient, walletClient } from "./chain.js";
import { Store } from "./store.js";
import { Indexer } from "./indexer.js";
import { Relayer } from "./relayer.js";
import { Api } from "./api.js";

const cfg = loadConfig();
const client = publicClient(cfg);
const store = new Store(cfg.dataDir);
const indexer = new Indexer(cfg, client, store);
const relayer = new Relayer(cfg, client, walletClient(cfg), precompileClient(cfg));
const api = new Api(cfg, client, store, indexer, relayer);

api.listen();

async function loop() {
  if (!contractsReady(cfg)) {
    console.log("indexer idle: set REGISTRY_ADDRESS, FACTORY_ADDRESS, EXECUTOR_ADDRESS");
    return;
  }
  try {
    const result = await indexer.syncOnce();
    if (result.logs > 0) console.log("indexed", result);
  } catch (err) {
    console.error("index error", err instanceof Error ? err.message : err);
  }
}

await loop();
setInterval(loop, cfg.pollMs);
