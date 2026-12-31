import test from "node:test";
import assert from "node:assert/strict";

test("health against live X Layer RPC returns the current block", async () => {
  const res = await fetch("https://rpc.xlayer.tech", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_blockNumber", params: [] }),
  });
  const json = (await res.json()) as { result: string };
  const block = Number.parseInt(json.result, 16);
  assert.ok(block > 0);
});
