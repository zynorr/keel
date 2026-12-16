# Keel MVP — Scope, Invariants, Status

## What ships in v1

| Area | Status |
|---|---|
| Permissionless Flap vault factory (`VaultFactoryBaseV2`, spec `v2.4`) | ✅ |
| Beacon-proxy vaults, Guardian-only upgrade/lock | ✅ |
| V3 balance-delta revenue accounting | ✅ |
| Factory commission lien (Flap-recommended formula, disclosed in `description()`) | ✅ |
| Graduation gate (`getTokenV8Safe().status == 4`, pool from Portal) | ✅ |
| Pancake V2 buys (`swapExactETHForTokensSupportingFeeOnTransferTokens`) with slippage cap | ✅ |
| Liquidity add + LP burn to `0x…dEaD` | ✅ |
| Counter-cyclical dip band (burn a share of dip-bought tokens) | ✅ |
| Flap Trigger Service automation (self-funding fee reserve) | ✅ |
| On-chain UI schema for Flap's generic vault page | ✅ |
| Fork smoke test | ✅ (gated on `BSC_RPC_URL`) |

## Explicitly deferred (documented, not stubbed)

1. **VaultEX intent swaps.** `IFlapVaultEx` supports **ERC-20 only** and `requestSwap` is not payable
   (verified in the official interface). Keel v1 is native-BNB only, so buys go through the Pancake
   router. When Keel adds ERC-20 quote vaults, swap requests route through VaultEX with a consumer
   callback and an on-chain `minOut` guard. See `docs/REFERENCES.md`.
2. **ERC-20 quote tokens.** `isQuoteTokenSupported` returns true only for native BNB. This is
   intentional: the vault's accounting and router path are native-only until the VaultEX path ships.
3. **Pool Launch.** Keel is a bonding-curve VaultPortal factory. Pool Launch requires audited +
   enabled Launcher/Vault factories and is a separate product.
4. **Custom vault UI package.** v1 ships the generic `vaultUISchema()`. The bespoke component
   (`flap-vault-component-template`) is Phase 2 of the GTM plan and requires the audit first.
5. **Token Locker.** LP is burned in v1. Locker admission of Pancake LP tokens via
   `FlapTokenRegistry` is unverified; burning is the safe default.

## Security invariants

1. `accountedQuote == address(this).balance` after every sync (no pending revenue).
2. `commissionAccrued + uncommissionedRevenue <= accountedQuote` always;
   `spendableQuote = accountedQuote - commissionAccrued - uncommissionedRevenue`. Both liens are
   reserved until settled (a failed tax-rate read can never leak commission money into a buy).
3. Every outflow (buy, liquidity, trigger fee, commission claim) decrements `accountedQuote` in the
   same transaction.
4. `receive()` is O(1): two SSTOREs + one event, no external calls.
5. External reads that can fail (tax rate, trigger fee) use low-level `staticcall` and degrade to 0
   instead of reverting revenue processing.
6. `compound()` reverts rather than buying when: paused, not graduated, below `minCompoundQuote`,
   quote calculation empty, or router slippage exceeds `maxSlippageBps`.
7. `addLiquidity()` measures actual quote spent from the balance delta, so router refunds cannot be
   double-counted as revenue.
8. Guardian-only: pause/unpause, config, beacon upgrade, upgrade lock, fee receiver.
9. Factory mints a vault only when called by the chain's VaultPortal, native quote, valid config.
10. Beacon upgrade authority is the factory, and only the Guardian can call factory upgrade/lock.

## Test matrix (46 unit + 3 fork)

| Suite | Coverage |
|---|---|
| `KeelCore.t.sol` | launch, validation, schema, accounting, commission formulas (1/3/10%), failed tax read retry, claim, pause, config bounds, Guardian upgrade/lock, fee receiver |
| `KeelEngine.t.sol` | graduation gate, min compound, buy math, slippage revert, partial/full liquidity, LP burn accounting, dip burn, views |
| `KeelTrigger.t.sol` | arm/fee accounting, not-configured, below-fee, only-service callback, compound + re-arm, paused behavior, self-call guard |
| `KeelFork.t.sol` | **full real-path fork**: real VaultPortal launch with Keel factory, real Tax Token V3 vanity 7777, real curve buy, real `TaxProcessor.dispatch`, revenue + commission, Guardian pause. Requires `BSC_RPC_URL`. |

Fork suite: **3 passed** on BSC block ~139.65M (`forge test --match-contract KeelFork -vv`).

## Deploy

```powershell
$env:KEEL_FEE_RECEIVER="0x..."
$env:BSC_RPC_URL="https://bsc-dataseed.binance.org"
forge script script/DeployKeel.s.sol --rpc-url $env:BSC_RPC_URL --broadcast
```

Then launch a token through VaultPortal with `vaultFactory = <factory>`, `quoteToken = 0`,
`mktBps >= 3000`, `tokenVersion = TOKEN_TAXED_V3`, salt suffix `7777`.

## Custom Vault UI (new)

Source package: [`ui/keel-vault`](ui/keel-vault) — `Component.tsx`, `VaultABI.ts`, `i18n.json`,
`manifest.json`, plus a README with binding/submission steps.

Validated against the official template (`flap-sh/flap-vault-component-template`):

| Gate | Result |
|---|---|
| `vault:check keel-vault` | ✅ exit 0 |
| `yarn typecheck` | ✅ 0 errors |
| `vault:e2e keel-vault --chain 97` | ✅ 12/12 checks, 0 blocking, 0 warnings |
| `vault:package keel-vault` | ✅ `ui/keel-vault.zip` (15,231 B) |
| `vault:verify-package` | ✅ exit 0 |

The manifest binds the **BSC testnet** deployment:
factory `0xD7E1BAad4d4fc6c71d05B295564d04E971bAcf6E`, proof token
`0xf8ac72e7adefbce6ff22d9a9238512933e247777` (Flap public test CA, no Keel vault). Replace with the
production chain-56 factory/CA and rerun `check → e2e → package → verify-package` before Workbench
submission.

Reproduce the fork deployment:

```powershell
anvil --fork-url $BSC_RPC_URL --chain-id 56 --port 8545
$env:KEEL_FEE_RECEIVER="0xf39F..."
forge script script/DeployKeelFork.s.sol --rpc-url http://127.0.0.1:8545 --broadcast `
  --private-key $ANVIL_PK --slow
# writes deployments/fork.json
```

Then, in the template checkout:

```powershell
$dst = "references/flap-vault-component-template/src/vaults/keel-vault"
New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item ui/keel-vault/Component.tsx,ui/keel-vault/VaultABI.ts,ui/keel-vault/i18n.json,ui/keel-vault/manifest.json $dst
cd references/flap-vault-component-template
corepack yarn install
corepack yarn vault:register keel-vault
$env:VAULT_CHECK_RPC_97="https://data-seed-prebsc-1-s1.binance.org:8545"
corepack yarn vault:check keel-vault
corepack yarn vault:e2e keel-vault --chain 97
```

## Testnet deployment

**Deployed on BSC testnet (chain 97).**

| Item | Value |
|---|---|
| KeelVaultFactory | `0xD7E1BAad4d4fc6c71d05B295564d04E971bAcf6E` |
| Deploy tx gas | 8,840,497 @ 0.1 gwei = 0.000884 tBNB |
| Deploy tx | https://testnet.bscscan.com/tx/0x65649aad6a4c40ab6e447b694efe9afec9aa05cd0b9fe2a9e3305fc9df645845 |
| Deployer (key in gitignored `.env.testnet`) | `0xB614216dd4011f6df354dE3e3f5793eA0263Bd54` |
| Verified Pancake V2 testnet router | `0x9Ac64Cc6e4415144C455BD8E4837Fea55603e5c3` (`WETH()` = `0xae13…a7cd`) |
| Testnet VaultPortal | `0x027e3704fC5C16522e9393d04C60A3ac5c0d775f` |
| Testnet Tax Token V3 impl | `0xE6Ff967a887084c16D0fD71548CF709542cc1557` |
| Testnet Trigger Service | `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2` |
| Deployment record | `deployments/testnet.json` |

Reproduce:

```powershell
# load .env.testnet into the shell (do not commit it)
Get-Content .env.testnet | ForEach-Object {
  if ($_ -match '^([^#=]+)=(.*)$') { Set-Item -Path ("Env:" + $matches[1]) -Value $matches[2] }
}
forge script script/DeployKeelTestnet.s.sol `
  --rpc-url $env:BSC_TESTNET_RPC_URL --private-key $env:PRIVATE_KEY --broadcast --slow `
  --with-gas-price 100000000 --priority-gas-price 100000000

# rewrite ui/keel-vault/manifest.json to chain 97 + the deployed factory + public test CA
node scripts/set-keel-testnet-binding.mjs

# validate on testnet
$env:VAULT_CHECK_RPC_97=$env:BSC_TESTNET_RPC_URL
cd references/flap-vault-component-template
# copy four core files, register, then:
corepack yarn vault:check keel-vault
corepack yarn vault:e2e keel-vault --chain 97
corepack yarn vault:package keel-vault
corepack yarn vault:verify-package dist/keel-vault.zip
```

## Mainnet readiness checklist

- [x] Full unit suite green
- [x] Full-path BSC fork tests (real VaultPortal + real curve tax dispatch)
- [x] Custom Vault UI package (testnet E2E 12/12, package + verify green)
- [x] BSC testnet factory deployed and UI manifest switched to chain 97
- [ ] External audit (600 USDT via `VaultPortal.payAudit`, once per factory)
- [ ] CA Store submission + featured-template request
- [ ] Pilot with 3–5 tax tokens; publish before/after liquidity metrics

## Known open questions

1. Whether Flap tax tokens charge tax on transfers into the pair during `addLiquidity`. Fork-test
   before mainnet; the engine measures actual balances and tolerates partial fills, but a tax could
   reduce the paired amount. If material, add an `addLiquidity` slippage buffer or defer LP adds.
2. Whether `FlapTokenRegistry` admits Pancake LP tokens for `FlapTokenLocker`. If yes, replace the
   burn with a locker deposit in v1.1.
3. Whether a custom UI can be published before the audit badge (legacy docs say after). Plan: launch
   permissionless with the generic UI, then submit the custom package.
4. Trigger Service fee changes: the vault reserves the current fee before each buy; if the fee rises
   between reserve and re-arm, the next re-arm is skipped (safe, no revert).
