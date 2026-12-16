# Build Manifest

## Toolchain

| Tool | Version |
|---|---|
| Foundry | 1.8.1 (commit `982849d3`) |
| solc | 0.8.26 (auto-downloaded by Foundry) |
| optimizer | enabled, `runs = 200` (chosen for EIP-170 margin: KeelVault 20,986 B runtime) |
| git | 2.55.0.windows.5 |
| Node (UI only) | 24.20.0 |

## Vendored sources

| Source | Repo | Commit |
|---|---|---|
| `src/flap/*` (all interfaces + base contracts) | https://github.com/flap-sh/FlapVaultExample | `5949cc7eb99bcb5ac5f679cc710ae456e627f12a` |
| Pool Launch reference (not vendored yet) | https://github.com/flap-sh/FlapPoolLaunchVaultExample | `29334f689774f6b3a39720b3fc802ab0d6a61718` |
| `lib/forge-std`, `lib/openzeppelin-contracts`, `lib/openzeppelin-contracts-upgradeable` | copied from the FlapVaultExample checkout | same as above |

`lib/` and `references/` are gitignored. To bootstrap a fresh clone:

```powershell
git clone --depth 1 https://github.com/flap-sh/FlapVaultExample references/FlapVaultExample
New-Item -ItemType Directory -Force lib | Out-Null
robocopy references/FlapVaultExample/lib/forge-std lib/forge-std /E
robocopy references/FlapVaultExample/lib/openzeppelin-contracts lib/openzeppelin-contracts /E
robocopy references/FlapVaultExample/lib/openzeppelin-contracts-upgradeable lib/openzeppelin-contracts-upgradeable /E
Copy-Item references/FlapVaultExample/src/flap/* src/flap/
```

## Commands

```powershell
forge build          # compile
forge test -vvv      # full suite
forge fmt --check    # formatting gate
```

Foundry 1.8 emits `note[...]` lint diagnostics for the vendored Flap sources (FIXME comments,
unindexed event fields). They are informational and do not fail the build (`EXIT 0`).

## Status log

| Phase | State | Commit |
|---|---|---|
| 0 - references + scaffold | done | 6a3342e |
| 1 - vendored Flap contracts compile | done | 6a3342e |
| 2 - factory + vault core + tests | done (27 tests) | b6ae295 |
| 3 - Pancake engine + LP burn + dip band | done (38 tests) | 4d08dc4 |
| 4 - Trigger automation + safe reads | done (46 tests) | 1006caa |
| 5 - deploy scripts + full-path fork tests | done (3 fork tests) | 5282041 / 1eca816 |
| 6 - custom Vault UI | done (check/typecheck/e2e/package/verify) | c030d4b / 10613bd |
| 7 - BSC testnet factory + chain-97 manifest | done | (this commit) |
| 8 - audit + CA Store + pilot launches | next | - |
