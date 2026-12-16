# Keel Vault UI — Validation Log

Template: `flap-sh/flap-vault-component-template` **v0.1.56 / 1665d13**.

## Gates

| Gate | Result |
|---|---|
| `vault:register keel-vault` | ✅ registered |
| `yarn vault:check keel-vault` | ✅ exit 0 |
| `yarn typecheck` | ✅ 0 errors |
| `yarn vault:e2e keel-vault --chain 56` | ⏳ re-running on v0.1.56 (see final log) |
| `yarn vault:package keel-vault` | ⏳ pending E2E |
| `yarn vault:verify-package dist/keel-vault.zip` | ⏳ pending package |

## Fork binding used by the manifest

| Contract | Address |
|---|---|
| KeelVaultFactory (Anvil BSC fork) | `0xe1AAfe462382e8ca01F8E06B42f04e65fE2fD2CB` |
| Proof token `KEELT` (suffix 7777) | `0xE8d3AbFA0364ac729Cc8b7afc6a56b39e9107777` |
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
