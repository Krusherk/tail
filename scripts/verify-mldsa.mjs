#!/usr/bin/env node
// Verify one ML-DSA-65 signature against the live X Layer mainnet precompile.
// Usage: node scripts/verify-mldsa.mjs

import { createHash } from "node:crypto";
import {
  decodeOutput,
  encodeVerifyInput,
  estimateGas,
  ethCallRequest,
  generate,
  sign,
  toHex,
  verify,
} from "../vendor/xlayer-pqc/ml-dsa/index.js";

const RPC = process.env.XLAYER_RPC_URL || "https://rpc.xlayer.tech";

const { secretKey, publicKey } = generate();
const msg = new Uint8Array(createHash("sha3-256").update("tail-phase1-verify").digest());
const sig = sign(secretKey, msg);
secretKey.fill(0);

if (!verify(publicKey, msg, sig)) {
  throw new Error("local ML-DSA verify failed");
}

async function call(input) {
  const body = {
    jsonrpc: "2.0",
    id: 1,
    method: "eth_call",
    params: [ethCallRequest(input), "latest"],
  };
  const res = await fetch(RPC, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
  const json = await res.json();
  if (json.error) throw new Error(JSON.stringify(json.error));
  return json.result;
}

const validInput = encodeVerifyInput(publicKey, sig, msg);
const validOut = await call(validInput);
const tampered = new Uint8Array(sig);
tampered[0] ^= 0xff;
const invalidOut = await call(encodeVerifyInput(publicKey, tampered, msg));

console.log("rpc            ", RPC);
console.log("precompile     ", "0x786c617965720000000000000000000000000100");
console.log("pk bytes       ", publicKey.length);
console.log("sig bytes      ", sig.length);
console.log("msg            ", toHex(msg));
console.log("estimate gas   ", estimateGas(msg.length));
console.log("valid result   ", validOut, decodeOutput(validOut));
console.log("invalid result ", invalidOut, decodeOutput(invalidOut));

if (!decodeOutput(validOut) || decodeOutput(invalidOut)) {
  process.exit(1);
}
