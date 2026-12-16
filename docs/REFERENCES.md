# Keel — Verified References (no-guesswork checklist)

All interfaces under `src/flap/` are **vendored verbatim** from the official Flap repository
[`flap-sh/FlapVaultExample`](https://github.com/flap-sh/FlapVaultExample) (`src/flap/`), cloned at
commit recorded in `docs/BUILD.md`. Do not edit vendored files; upgrade by re-copying.

## Official docs

| Topic | URL |
|---|---|
| Developers hub (v2) | https://docs.flap.sh/en/flap/v2/developers |
| Deployed contract addresses | https://docs.flap.sh/en/flap/v2/developers/deployed-contract-addresses |
| Bonding curve mechanism | https://docs.flap.sh/en/flap/v2/developers/bonding-curve/basic-and-mechanism |
| Launch tokens (bonding curve) | https://docs.flap.sh/en/flap/v2/developers/bonding-curve/launch-tokens |
| Build on bonding curve (vaults) | https://docs.flap.sh/en/flap/v2/developers/bonding-curve/build-on-bonding-curve |
| Vault & VaultFactory spec (legacy) | https://docs.flap.sh/en/flap/developers/vault-developers/vault-and-vaultfactory-specification |
| Vault UI package | https://docs.flap.sh/en/flap/developers/vault-developers/building-a-vault-ui |
| Registered vaults / CA Store | https://docs.flap.sh/en/flap/developers/token-launcher-developers/registered-vaults |
| FlapVaultEx | https://docs.flap.sh/en/flap/v2/developers/flap-infrastructures/flap-vault-ex |
| Trigger Service | https://docs.flap.sh/en/flap/v2/developers/flap-infrastructures/flap-trigger-service |
| Flap Shared Indexer | https://docs.flap.sh/en/flap/v2/developers/flap-infrastructures/flap-shared-indexer |
| Token Locker | https://docs.flap.sh/en/flap/v2/developers/flap-infrastructures/flap-token-locker |
| Flap Apps (draft) | https://docs.flap.sh/en/flap/v2/developers/flap-apps |

## Key addresses (BNB Chain mainnet, chainId 56)

| Contract | Address |
|---|---|
| Bonding-curve Portal | `0xe2cE6ab80874Fa9Fa2aAE65D277Dd6B8e65C9De0` |
| VaultPortal | `0x90497450f2a706f1951b5bdda52B4E5d16f34C06` |
| Tax Token V3 impl (vanity 7777) | `0x024f18294970B5c76c0691b87f138A0317156422` |
| FlapVaultEx (proxy) | `0x000048Df69f3d2af22Df6DC2d3B01FB592b90000` |
| Trigger Service | `0xcf4EE25035CF883895110f367F5BA8172416a7F9` |
| Flap Guardian | `0x9e27098dcD8844bcc6287a557E0b4D09C86B8a4b` |
| FlapTokenLocker | `0x0000A8B6741441BB4Ba0DFE313a2bc7b2Cf10000` |
| FlapTokenRegistry (locker admission) | `0x0000e9f9F5e469f0EEC27F192B4DdDE04D4c0000` |
| WBNB (BSC) | `0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c` |
| PancakeSwap V2 Router | `0x10ED43C718714eb63d5aA57B78B54704E256024E` |
| PancakeSwap V2 Factory | `0xcA143Ce32Fe78f1f7019d7d551a6402fC5350c73` |

BNB testnet VaultPortal: `0x027e3704fC5C16522e9393d04C60A3ac5c0d775f`;
testnet Portal: `0x5bEacaF7ABCbB3aB280e80D007FD31fcE26510e9`;
testnet Guardian: `0x76Fa8C526f8Bc27ba6958B76DeEf92a0dbE46950`;
testnet WBNB: `0xae13d989daC2f0dEbFf460aC112a837C89BAa7cd`.
testnet Pancake V2 router: **not hardcoded** — set `KEEL_ROUTER` after verifying the address on-chain.
testnet Trigger Service: `0x560E9830926C9e0EB98a59c6b9902383Fc0D9Eb2`.

## Hard constraints verified from source

1. `newVault` is callable **only by the chain's VaultPortal** — factories must enforce it
   (`FreeCoinV3Beacon` pattern). The `taxToken` argument is a **predicted** address; the token
   does not exist yet.
2. Vaults must implement `VaultBaseV3`: `vaultQuoteToken()` immutable, light `receive()`,
   balance-delta accounting (`accountedQuote`), and decrement the baseline on **every** outflow.
3. Beacon proxy + Guardian-only upgrades are required for the low-risk badge (`upgradeVaultImplementation`,
   `lockVaultUpgrades`).
4. Factory spec versions seen in source: base default `"v2.2"`, FreeCoin example `"v2.3"`.
   Current docs instruct `"v2.4"`. Keel returns `"v2.4"`.
5. `VaultPortal.newTokenV6WithVault` is **permissionless**; requires `mktBps > 0` and
   `factory.isQuoteTokenSupported(quoteToken)`. `newTokenV7WithVault` is whitelisted (Gift Vault only) — Keel targets V6.
6. Tax token V3 migration: `migratorType = 1` (V2 pool, i.e. PancakeSwap V2 on BSC). Non-tax V7 uses
   `migratorType = 3` (Pancake Infinity CL). Keel targets tax tokens only.
7. `IPortal.getTokenV8Safe(token)` returns `TokenStateV8Safe`; `status == 4` means DEX-listed,
   `pool` is the V2 pair. `status == 1` means on the bonding curve.
8. `IFlapVaultEx` **supports ERC-20 only**: `ExactInputParams { inputToken, outputToken, inputAmount }`,
   and `requestSwap` is **not payable**. Native BNB must be wrapped (WBNB) before using VaultEX.
   FOT/rebasing tokens are rejected.
9. `FlapTriggerService.requestTrigger{value: getFee()}(executeAfter)`; callback
   `trigger(requestId)`; fee `0.0002 BNB`; max callback gas `2,000,000`; execution is a lower bound.
10. Audit: `VaultPortal.payAudit(orderId)`, 600 USDT per factory (current docs). Spec checker lives at
    `.agents/skills/flap-vault-spec-checker` in `FlapVaultExample`.
11. Vault UI: `flap-vault-component-template`, manifest binds `chainId + factory/vault/token`,
    risk banner mandatory, `yarn vault:check` → `vault:e2e` → `vault:package`.
12. Commission: recommended ~0.06% of volume at any tax rate
    (`taxRateBps <= 100 ? revenue * 600 / 10000 : revenue * 6 / taxRateBps`); must be disclosed in
    `description()`.

## Findability / discoverability

- CA Store (`https://flap.sh/bnb/CAstore`) lists featured vault templates and allows any factory
  address to be used ("Launch from Factory"). Submission is via the same page ("Submit Project").
- `VaultPortal.getVault/tryGetVault` returns `VaultInfo { vault, vaultFactory, description, isOfficial, riskLevel }`;
  universal event `FlapTaxVaultTokenCreated(address indexed token, address indexed vault, address indexed vaultFactory)`.

## Known deviations from the ideal (documented in code)

- `IFlapVaultEx` cannot swap native BNB; Keel v1 performs buys through PancakeSwap directly and keeps a
  VaultEX-consumer path for ERC-20 quote vaults (v1.1).
- `FlapTokenLocker` admission of arbitrary Pancake LP is unverified; Keel v1 **burns** LP to `0x…dEaD`.
