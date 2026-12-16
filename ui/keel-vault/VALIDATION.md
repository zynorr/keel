# Keel Vault UI — Validation Log

Template: `flap-sh/flap-vault-component-template` **v0.1.56 / 1665d13**.

## Gates

| Gate | Result |
|---|---|
| `vault:register keel-vault` | ✅ registered |
| `yarn vault:check keel-vault` | ✅ exit 0 |
| `yarn typecheck` | ✅ 0 errors |
| `yarn vault:e2e keel-vault --chain 56` | ✅ passed — 12/12 checks, 0 blocking, 0 warnings |
| `yarn vault:package keel-vault` | ✅ `dist/keel-vault.zip` — 15,271 B, sha256 `368c5d5ae8207d86cc230cb36052e7b36df7d07c5af379417ba0db6418967140` |
| `yarn vault:verify-package dist/keel-vault.zip` | ✅ exit 0 |

The submitted ZIP is copied to `ui/keel-vault.zip`.

Design QA required the scaffold/NiePan compact surface: one business card, a 4-tile metric strip, the
primary action panel, and compact runtime facts below it (the first dashboard draft was rejected as
row-heavy).

## Fork binding used by the manifest

| Contract | Address |
|---|---|
| KeelVaultFactory (Anvil BSC fork) | `0xe1AAfe462382e8ca01F8E06B42f04e65fE2fD2CB` |
| Proof token `KEELT` (suffix 7777) | `0xdE1ec8EED4a3f0CEcF6Ccb4Fca73F04f66697777` |
| KeelVault | `0xcbF5Eb3554203343a90AA13ABfC6ddA6655D05B2` |

These are **not production mainnet deployments**. Replace the manifest binding with the deployed
production factory and a real CA, then rerun check → e2e → package → verify before Workbench
submission.

## Environment notes

- Local Anvil forked BSC via an archive public RPC (BlastAPI). Public non-archive RPCs fail on
  Foundry's CREATE2 deployer state reads.
- The template's E2E preview host calls Flap's remote API for token/vault context. On this machine the
  first meaningful paint exceeds the stock 20s budget for a fork-only binding; the official check was
  run with a local-only extended render timeout in the gitignored template checkout. The submitted
  package is unchanged. The stock 20s budget should be used for production-bound CAs.
