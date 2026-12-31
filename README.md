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
- `RouteAdapter` — routes a swap across Uniswap v2/v3/v4, PotatoSwap v2/v3, and DYORSwap v2. Uses a direct pool when it quotes better, otherwise USD₮0 <-> WOKB <-> token.
- `TailExecutor` — permissionless submit path. Pays gas only.

## Rules

Caller signs:

`keccak256(abi.encode(typehash, caller, nonce, tokenIn, tokenOut, sizeBps, deadline, chainId))`

Each vault stores `lastNonce`. A nonce must be strictly greater than the last one executed on that vault.

Follower defaults and caps:

- max loss 20% of cost basis: copying stops and the vault exits to USD₮0
- buys are capped at 10% of vault NAV; sells may close up to 100% of the token balance
- buys skip a token below the follower liquidity threshold; sells are not skipped for liquidity
- `minOut` is 3% below the adapter quote on buys and sells

Fees apply only to profit above the high-water mark: 10% to the caller, 2% to the treasury.

Bond: one balance per caller. Default `MIN_BOND` is 0.15 USD₮0 and can be overridden at deploy. On unfollow or `settle()`, a loss is recorded. When the caller has no followers left, the remaining bond is split pro rata by recorded loss. Bond cannot be withdrawn while the caller still has followers.

## Routes verified onchain

The adapter quotes every supported direct pool and every WOKB hop, then swaps the best quote. Fork tests bought with 10% of a 1 USD₮0 vault and sold 100% back to USD₮0.

| Token | Markets verified onchain |
| --- | --- |
| VECT `0xB415e2B53BC2AD3623BbbdB1384D70572Da1698b` | Uniswap v2 VECT/WOKB `0xb1ADAdD801bf0A6eB2eeB2700b1595195771d283`; Uniswap v4 VECT/USD₮0 pools also have liquidity |
| XENO `0x69D144E18322B8e128C881F0947c76D4001fC9E9` | Uniswap v4 XENO/USD₮0 fee 50000, tick spacing 500, hooks `0x0`, pool id `0x5a8e0ea860e74dc0c7232d1b9037f42d1434ab02a6d24aa73004cc372acfe38d` |
| XDOG `0x0cc24c51BF89c00c5afFBfCf5E856C25ecBdb48e` | DYORSwap v2 XDOG/WOKB `0x3Ea2a2F97A8BF3bbb1a3539bce45c612982EA9bF`; PotatoSwap v2 XDOG/WOKB; Uniswap v4 XDOG/USD₮0 |
| XLAUNCH `0xBE3e9B9718d9A82Dc557e6A34371d0e93791c0De` | Uniswap v3 XLAUNCH/WOKB 1% `0x70540912a07ae64cd2244B27406229BCCfcfab47` |
| XXX `0x515BBFD2CCd315d16e1663487a02D49CcDFF0AD4` | Uniswap v3 XXX/WOKB 1% `0x70e2027da716F7Be05d4659fe679c5f1DA87eFdd` |

Verified routers and factories: Uniswap v2 factory `0xDf38F24fE153761634Be942F9d859f3DBA857E95`, Uniswap v2 router `0x182a927119D56008d921126764bF884221b10f59`, Uniswap v4 PoolManager `0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32`, StateView `0x76Fd297e2D437cd7f76d50F01AfE6160f86e9990`, V4Quoter `0x8928074CA1b241D8Ec02815881c1Af11E8bC5219`, PotatoSwap v2 factory `0x630DB8E822805c82Ca40a54daE02dd5aC31f7fcF`, PotatoSwap v3 factory `0xa1415fAe79c4B196d087F02b8aD5a622B8A827E5`, DYORSwap factory `0x2CcaDb1e437AA9cDc741574bDa154686B1F04C09`.

## Bond example

Caller locks 100 USD₮0. Follower deposits 1,000. After trading, unfollow NAV is 910. Loss is 90. Registry sends 90 from the bond to the follower. If a later follower is also down 90 and only 10 remains, that follower receives 10.

## Tests

```bash
forge test --match-contract TailTest
forge test --match-contract TailForkTest --fork-url https://rpc.xlayer.tech
forge test --match-contract TailMemeForkTest --fork-url https://rpc.xlayer.tech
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

Dry-run on a mainnet fork estimated about 9.79e6 gas for the full script. Default `MIN_BOND` is `150000` (0.15 USD₮0).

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
