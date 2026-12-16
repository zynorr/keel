# Keel 🦋

**Protocol-owned liquidity vault for Flap tax tokens on BNB Chain.**

Keel is a permissionless Flap Vault Factory. A tax token launched with a Keel vault routes part of
its trading tax into the vault; after the token graduates to PancakeSwap, Keel converts accumulated
quote into token + quote liquidity, adds it to the Pancake V2 pair, and **burns the LP** — so every
launch graduates into a deeper, permanently owned market instead of a one-time buyback candle.

- Winner concept of the Flap Co-Build Development Track research.
- Built on the official `VaultBaseV3` / `VaultFactoryBaseV2` from `flap-sh/FlapVaultExample`.
- Native BNB only in v1 (Flap's current V6 vault path); ERC-20 quote + VaultEX path is scaffolded.

## Docs

- [`docs/REFERENCES.md`](docs/REFERENCES.md) — verified Flap docs, addresses, and hard constraints.
- [`docs/BUILD.md`](docs/BUILD.md) — toolchain, vendored source commits, status log.

## Quick start

```powershell
forge build
forge test -vvv
```

## Layout

```
src/flap/        vendored Flap interfaces + base contracts (do not edit)
src/keel/        KeelVaultFactory, KeelVault, external interfaces
test/            unit tests with mocks (fork tests gated behind BSC_RPC_URL)
script/          deployment scripts
```

## License

MIT.
