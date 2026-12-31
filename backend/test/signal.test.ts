import test from "node:test";
import assert from "node:assert/strict";
import { generate, sign, toHex } from "xlayer-pqc/ml-dsa";
import { parseSignal, signalDigest, verifyLocal } from "../src/signal.ts";

test("digest matches the contract encoding and local verify accepts a real signature", () => {
  const signal = parseSignal({
    caller: "0x000000000000000000000000000000000000cA11",
    nonce: "1",
    tokenIn: "0x779Ded0c9e1022225f8E0630b35a9b54bE713736",
    tokenOut: "0xe538905cf8410324e03A5A23C1c177a474D59b2b",
    sizeBps: 1000,
    deadline: "1999999999",
    chainId: "196",
  });
  const digest = signalDigest(signal);
  assert.equal(digest, "0xb62a91cd496d81f4509cda3d2d7d71d33071b35e60d8f5e8e2d71d3c65dc9afe");

  const pair = generate();
  const msg = Uint8Array.from(Buffer.from(digest.slice(2), "hex"));
  const signature = sign(pair.secretKey, msg);
  assert.equal(verifyLocal(toHex(pair.publicKey), toHex(signature), digest), true);
  signature[0] ^= 0xff;
  assert.equal(verifyLocal(toHex(pair.publicKey), toHex(signature), digest), false);
});

test("rejects a trade size above the 10% cap", () => {
  assert.throws(() =>
    parseSignal({
      caller: "0x000000000000000000000000000000000000cA11",
      nonce: "1",
      tokenIn: "0x779Ded0c9e1022225f8E0630b35a9b54bE713736",
      tokenOut: "0xe538905cf8410324e03A5A23C1c177a474D59b2b",
      sizeBps: 1001,
      deadline: "1999999999",
      chainId: "196",
    }),
  );
});
