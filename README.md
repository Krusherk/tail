# Tail

Copy trading on X Layer mainnet (chain 196). Phase 1 is contracts, tests, a caller CLI, and deploy scripts. No website.

Followers deposit USD₮0 into their own vault and pick a caller. When the caller signs a trade, anyone can submit that signature. The vault checks the ML-DSA-65 signature on the X Layer precompile before swapping.

## Addresses (verified onchain)

| Item | Address |
| --- | --- |
| RPC | `https://rpc.xlayer.tech` |
| Vault asset USD₮0 (OKLink symbol USDT, 6 decimals) | `0x779Ded0c9e1022225f8E0630b35a9b54bE713736` |
| Bridged USDT (thin Uniswap depth) | `0x1E4a5963aBFD975d8c9021ce480b42188849D41d` |
| WOKB | `0xe538905cf8410324e03A5A23C1c177a474D59b2b` |
| Uniswap v3 factory | `0x4B2ab38DBF28D31D467aA8993f6c2585981D6804` |
| Uniswap SwapRouter02 | `0x4f0C28f5926AFDA16bf2506D5D9e57Ea190f9bcA` |
| Uniswap QuoterV2 | `0xD1b797D92d87B688193A2B976eFc8D577D204343` |
| ML-DSA-65 precompile | `0x786C617965720000000000000000000000000100` |

USD₮0/WOKB 0.05% pool `0xe3BE6A0137f1b0602Fc1a4841686f43B340a5082` held about 50,185 USD₮0 when checked. Bridged USDT/WOKB 0.3% pool held about 5 USDT. The vault uses USD₮0.

SwapRouter02 `factory()` returned the Uniswap v3 factory and `WETH9()` returned WOKB.

## Contracts

- `MlDsa` — staticcall to the ML-DSA-65 precompile. Input `pk(1952) \|\| sig(3309) \|\| digest`.
- `CallerRegistry` — stores `keccak256(publicKey)` and a USD₮0 bond. Bond below `minBond` cannot take followers.
- `TailFactory` — deploys one EIP-1167 vault per follower.
- `TailVault` — follower funds, copy execution, loss limit, slippage, fees, withdraw.
- `UniswapV3Adapter` — SwapRouter02 adapter. Picks the deepest live fee-tier pool and skips zero-liquidity pools.
- `TailExecutor` — permissionless submit path. Pays gas only.

## Rules

Caller signs:

`keccak256(abi.encode(typehash, caller, nonce, tokenIn, tokenOut, sizeBps, deadline, chainId))`

Each vault stores `lastNonce`. A nonce must be strictly greater than the last one executed on that vault.

Follower defaults and caps:

- max loss 20% of cost basis: copying stops and the vault exits to USD₮0
- copied trade size at most 10% of vault NAV
- skip a non-quote token if adapter liquidity is below the follower threshold
- `minOut` is 3% below the adapter quote

Fees apply only to profit above the high-water mark: 10% to the caller, 2% to the treasury.

Bond: one balance per caller. On unfollow or `settle()`, if vault NAV is below cost basis, the registry pays `min(loss, remainingBond)` to that follower. Payout is first come, first served. Bond cannot be withdrawn while the caller still has followers.

## Bond example

Caller locks 100 USD₮0. Follower deposits 1,000. After trading, unfollow NAV is 910. Loss is 90. Registry sends 90 from the bond to the follower. If a later follower is also down 90 and only 10 remains, that follower receives 10.

## Tests

```bash
forge test --match-contract TailTest
forge test --match-contract TailForkTest --fork-url https://rpc.xlayer.tech
node scripts/verify-mldsa.mjs
```

Anvil/Foundry forks of X Layer do not run the PQ precompile (`eth_call` returns empty). Unit tests etch a mock at the precompile address. `scripts/verify-mldsa.mjs` checks one real signature against mainnet.

## CLI

```bash
cd vendor/xlayer-pqc && npm install
cd ../../cli && npm install
npx tsx src/cli.ts keygen --out caller-key.json
npx tsx src/cli.ts sign --key caller-key.json --signal signal.json --out signed.json
npx tsx src/cli.ts submit --signed signed.json --vault 0x... --executor 0x... --private-key $RELAYER_PRIVATE_KEY
```

`xlayer-pqc` is vendored from `okx/xlayer-sdk` (`pqc/js`). It is not on npm.

## Deploy

Do not deploy from this phase unless you intend to. The script reads `DEPLOYER_PRIVATE_KEY`. Optional: `TREASURY_ADDRESS`, `MIN_BOND`.

```bash
forge script script/Deploy.s.sol --rpc-url https://rpc.xlayer.tech --broadcast
```

Dry-run on a mainnet fork estimated about 6.93e6 gas for the full script.

## Backend

TypeScript service in `backend/`. It does not invent balances or trades. If contract addresses are unset, read endpoints return 503.

- Relayer: `POST /signals` with `{ signal, publicKey, signature }`. Checks the ML-DSA-65 signature locally and against the precompile, checks the registry key hash and each vault nonce, then submits `TailExecutor.execute` for every active follower vault. Retries failed submissions. The relayer key pays gas only.
- Indexer: reads `CallerRegistered`, `VaultCreated`, vault deposit/withdraw/copy/settle/unfollow events.
- API:
  - `GET /health`
  - `GET /callers` and `GET /callers/:address` — bond, follower count, total deposited, PnL
  - `GET /vaults/:address` and `GET /followers/:address` — NAV/balance, PnL, fees paid
  - `GET /trades` — recent `Copied` events with `https://www.oklink.com/xlayer/tx/<hash>`
  - `POST /index` — sync once

PnL is `nav + withdrawn + feesPaid - totalDeposited`, using live `navUsdt()` and indexed event totals.

```bash
cd vendor/xlayer-pqc && npm install
cd ../../backend && npm install
cp .env.example .env
# set REGISTRY_ADDRESS, FACTORY_ADDRESS, EXECUTOR_ADDRESS after a real deploy
# set RELAYER_PRIVATE_KEY only if this process should submit copies
npm start
```

`PRECOMPILE_RPC_URL` defaults to `XLAYER_RPC_URL`. Point it at `https://rpc.xlayer.tech` when the execution RPC cannot run the ML-DSA precompile.

```bash
npm test
```

Nothing in this phase broadcasts a mainnet deploy.
