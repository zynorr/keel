# Keel Vault UI — Validation Log

Template: `flap-sh/flap-vault-component-template` **v0.1.56 / 1665d13**.

## Gates

| Gate | Result |
|---|---|
| `vault:register keel-vault` | ✅ registered |
| `yarn vault:check keel-vault` | ✅ exit 0 |
| `yarn typecheck` | ✅ 0 errors |
| `yarn vault:e2e keel-vault --chain 97` | ✅ passed — 12/12 checks, 0 blocking, 0 warnings |
| `yarn vault:package keel-vault` | ✅ `dist/keel-vault.zip` — 15,233 B, sha256 `26e37eaa094d34bb6e3aaddfcd66820acb7f176cf13aa734fe4aab2235d296d3` |
| `yarn vault:verify-package dist/keel-vault.zip` | ✅ exit 0 |

The submitted ZIP is copied to `ui/keel-vault.zip`.

Design QA required the scaffold/NiePan compact surface: one business card, a 4-tile metric strip, the
primary action panel, and compact runtime facts below it (the first dashboard draft was rejected as
row-heavy).

## Testnet binding used by the manifest (chain 97)

| Contract | Address |
|---|---|
| KeelVaultFactory | `0xD7E1BAad4d4fc6c71d05B295564d04E971bAcf6E` |
| Proof token (Flap public test CA, suffix 7777) | `0xf8ac72e7adefbce6ff22d9a9238512933e247777` |

The public test CA has no Keel vault, so business reads degrade to unavailable states — expected for
this bootstrap stage. Before mainnet/Workbench production submission, replace the binding with the
production chain-56 factory and a real project CA, then rerun check → e2e → package → verify.

## Earlier local-fork validation (historical)

A local Anvil fork binding was used before testnet deployment:
factory `0xe1AA…D2CB`, token `0xdE1e…7777`, vault `0xcbF5…05B2`. The fork deployment script remains
in `script/DeployKeelFork.s.sol` for local integration work.

## Environment notes

- Local Anvil forked BSC via an archive public RPC (BlastAPI). Public non-archive RPCs fail on
  Foundry's CREATE2 deployer state reads.
- The template's E2E preview host calls Flap's remote API for token/vault context. On this machine the
  first meaningful paint exceeds the stock 20s budget for a fork-only binding; the official check was
  run with a local-only extended render timeout in the gitignored template checkout. The submitted
  package is unchanged. The stock 20s budget should be used for production-bound CAs.
