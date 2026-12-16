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

## Binding status (important)

The committed manifest currently binds a **local Anvil BSC fork** deployment used for validation:

| Contract | Address |
|---|---|
| KeelVaultFactory | `0xe1AAfe462382e8ca01F8E06B42f04e65fE2fD2CB` |
| Fork proof token (`KEELT`, suffix 7777) | `0xdE1ec8EED4a3f0CEcF6Ccb4Fca73F04f66697777` |
| KeelVault | `0xcbF5Eb3554203343a90AA13ABfC6ddA6655D05B2` |

These are **not mainnet deployments**. Before Workbench submission, replace `factoryAddress` and
`tokenAddresses` with the production factory and a real project/test CA on chain 56, then rerun
`vault:check` → `vault:e2e` → `vault:package` → `vault:verify-package`.

## Validate with the official template

```powershell
# copy only the four core files into the template
$dst = "references/flap-vault-component-template/src/vaults/keel-vault"
New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item ui/keel-vault/Component.tsx,ui/keel-vault/VaultABI.ts,ui/keel-vault/i18n.json,ui/keel-vault/manifest.json $dst

cd references/flap-vault-component-template
corepack yarn install
$env:VAULT_CHECK_RPC_56="http://127.0.0.1:8545"   # fork or production RPC
corepack yarn vault:check keel-vault
corepack yarn vault:e2e keel-vault --chain 56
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
