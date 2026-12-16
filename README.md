# Keel 🦋

**Protocol-owned liquidity vault for Flap tax tokens on BNB Chain.**

Keel is a permissionless Flap Vault Factory. A tax token launched with a Keel vault routes part of
its trading tax into the vault; after the token graduates to PancakeSwap, keepers convert accumulated
quote into token + quote liquidity, add it to the Pancake V2 pair, and **burn the LP** — so every
launch graduates into a deeper, permanently owned market instead of a one-time buyback candle.

Built on the official `VaultBaseV3` / `VaultFactoryBaseV2` from `flap-sh/FlapVaultExample`.

## Status

MVP complete: 46 unit tests + 3 full-path BSC fork tests + custom Vault UI (`ui/keel-vault`, packaged ZIP `ui/keel-vault.zip`; check/typecheck/e2e/package/verify all green). Factory deployed on **BSC testnet**: `0xD7E1BAad4d4fc6c71d05B295564d04E971bAcf6E`; UI manifest bound to chain 97. Not audited. Native-BNB quote only in v1.

- Factory: `KeelVaultFactory` (beacon proxy, spec `v2.4`, Guardian-only upgrades)
- Vault: `KeelVault` (V3 accounting, commission, Pancake engine, dip band, Trigger automation)
- Explicit deferrals and open questions: [`docs/MVP.md`](docs/MVP.md)
- Verified Flap references + addresses: [`docs/REFERENCES.md`](docs/REFERENCES.md)
- Toolchain + vendored commits: [`docs/BUILD.md`](docs/BUILD.md)

## How it works

```
creator → VaultPortal.newTokenV6WithVault(vaultFactory = Keel, quote = BNB, mktBps ≥ 30%)
        → KeelVaultFactory deploys BeaconProxy + initializes KeelVault
taxes   → vault.receive() recognizes revenue (balance delta, light)
post-graduation
        → compound():  reserve trigger fee → buy token on Pancake V2 (slippage-capped)
                       → if price < average cost by dipThreshold: burn dipBurnBps of the buy
        → addLiquidity(): pair pending tokens + quote at the pool ratio → LP → 0x…dEaD
automation
        → Flap Trigger Service calls trigger() → compoundFromTrigger() → re-arm (self-funding)
fees    → recommended commission accrued to the factory fee receiver, disclosed in description()
```

## Quick start

```powershell
forge build
forge test -vvv
```

Fork smoke test (optional):

```powershell
$env:BSC_RPC_URL="https://bsc-dataseed.binance.org"
forge test --match-contract KeelFork -vvv
```

Deploy:

```powershell
$env:KEEL_FEE_RECEIVER="0x..."
forge script script/DeployKeel.s.sol --rpc-url $env:BSC_RPC_URL --broadcast
```

## Layout

```
src/flap/        vendored Flap interfaces + base contracts (do not edit)
src/keel/        KeelVaultFactory, KeelVault, types, external interfaces
test/            unit tests with mocks; fork test gated behind BSC_RPC_URL
script/          deployment script
docs/            references, build manifest, MVP scope + invariants
```

## License

MIT.

