# Keel POL Vault UI

Custom Flap Vault UI for **KeelVault** — turns a tax token's trading tax into permanent
protocol-owned PancakeSwap liquidity.

## Source package

The four files Flap review expects:

```
Component.tsx   UI
VaultABI.ts     Keel ABI surface used by the UI
i18n.json       en + zh
manifest.json   artifactId + binding
```

## Binding status

The committed manifest binds the **BSC testnet** deployment:

| Contract | Address |
|---|---|
| KeelVaultFactory (chain 97) | `0xD7E1BAad4d4fc6c71d05B295564d04E971bAcf6E` |
| Proof token (Flap public test CA, suffix 7777) | `0xf8ac72e7adefbce6ff22d9a9238512933e247777` |

The public test CA is a package-proof token; it has no Keel vault, so live business reads degrade to
unavailable states (expected for this bootstrap stage). Before mainnet/Workbench production
submission, replace the binding with the production chain-56 factory and a real project CA, then
rerun `vault:check` → `vault:e2e` → `vault:package` → `vault:verify-package`.

## Validate with the official template

```powershell
# copy only the four core files into the template
$dst = "references/flap-vault-component-template/src/vaults/keel-vault"
New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item ui/keel-vault/Component.tsx,ui/keel-vault/VaultABI.ts,ui/keel-vault/i18n.json,ui/keel-vault/manifest.json $dst

cd references/flap-vault-component-template
corepack yarn install
$env:VAULT_CHECK_RPC_97="https://data-seed-prebsc-1-s1.binance.org:8545"
corepack yarn vault:check keel-vault
corepack yarn vault:e2e keel-vault --chain 97
corepack yarn vault:package keel-vault
corepack yarn vault:verify-package dist/keel-vault.zip
```

## UI behavior

- Always shows the contract risk status (mandatory) and phase badge.
- Reads: spendable quote, accrued commission, pending tokens, average cost, pool price, POL value,
  quote-to-LP, LP burned, paused state, dynamic `description()`.
- Writes (DEX-listed phase only): `compound`, `addLiquidity`; `sync` is available on curve and DEX.
- Missing vault/risk data renders unavailable states — it never invents balances or risk levels.

## Fork deployment (reproducible)

`script/DeployKeelFork.s.sol` deploys the factory and launches a real Tax Token V3 through the real
VaultPortal on an Anvil BSC fork. See the root `docs/MVP.md`.
