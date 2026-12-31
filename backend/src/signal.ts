import {
  encodeAbiParameters,
  keccak256,
  type Hex,
} from "viem";
import { fromHex, verify } from "xlayer-pqc/ml-dsa";

export const SIGNAL_TYPEHASH = keccak256(
  new TextEncoder().encode(
    "TailTradeSignal(address caller,uint256 nonce,address tokenIn,address tokenOut,uint16 sizeBps,uint64 deadline,uint256 chainId)",
  ),
);

export type TradeSignal = {
  caller: Hex;
  nonce: bigint;
  tokenIn: Hex;
  tokenOut: Hex;
  sizeBps: number;
  deadline: bigint;
  chainId: bigint;
};

export function parseSignal(raw: Record<string, unknown>): TradeSignal {
  const caller = String(raw.caller || "");
  const tokenIn = String(raw.tokenIn || "");
  const tokenOut = String(raw.tokenOut || "");
  if (!/^0x[0-9a-fA-F]{40}$/.test(caller)) throw new Error("invalid caller");
  if (!/^0x[0-9a-fA-F]{40}$/.test(tokenIn)) throw new Error("invalid tokenIn");
  if (!/^0x[0-9a-fA-F]{40}$/.test(tokenOut)) throw new Error("invalid tokenOut");
  const sizeBps = Number(raw.sizeBps);
  const sellingToQuote =
    tokenOut.toLowerCase() === "0x779ded0c9e1022225f8e0630b35a9b54be713736";
  const maxBps = sellingToQuote ? 10_000 : 1000;
  if (!Number.isInteger(sizeBps) || sizeBps <= 0 || sizeBps > maxBps) {
    throw new Error(sellingToQuote ? "sell sizeBps must be 1..10000" : "buy sizeBps must be 1..1000");
  }
  return {
    caller: caller as Hex,
    nonce: BigInt(String(raw.nonce)),
    tokenIn: tokenIn as Hex,
    tokenOut: tokenOut as Hex,
    sizeBps,
    deadline: BigInt(String(raw.deadline)),
    chainId: BigInt(String(raw.chainId)),
  };
}

export function signalDigest(signal: TradeSignal): Hex {
  return keccak256(
    encodeAbiParameters(
      [
        { type: "bytes32" },
        { type: "address" },
        { type: "uint256" },
        { type: "address" },
        { type: "address" },
        { type: "uint16" },
        { type: "uint64" },
        { type: "uint256" },
      ],
      [
        SIGNAL_TYPEHASH,
        signal.caller,
        signal.nonce,
        signal.tokenIn,
        signal.tokenOut,
        signal.sizeBps,
        signal.deadline,
        signal.chainId,
      ],
    ),
  );
}

export function hexBytes(hex: string, expected?: number): Uint8Array {
  const clean = hex.startsWith("0x") ? hex : `0x${hex}`;
  const bytes = fromHex(clean);
  if (expected !== undefined && bytes.length !== expected) {
    throw new Error(`expected ${expected} bytes, got ${bytes.length}`);
  }
  return bytes;
}

export function verifyLocal(publicKeyHex: string, signatureHex: string, digest: Hex): boolean {
  const pk = hexBytes(publicKeyHex, 1952);
  const sig = hexBytes(signatureHex, 3309);
  const msg = hexBytes(digest, 32);
  return verify(pk, msg, sig);
}

export function encodePrecompileInput(publicKeyHex: string, signatureHex: string, digest: Hex): Hex {
  const pk = publicKeyHex.startsWith("0x") ? publicKeyHex.slice(2) : publicKeyHex;
  const sig = signatureHex.startsWith("0x") ? signatureHex.slice(2) : signatureHex;
  const msg = digest.slice(2);
  return `0x${pk}${sig}${msg}` as Hex;
}
