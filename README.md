# Meowshell

![Meowshell](docs/images/meowshell-banner.png)

**2,222 pixel cats, fully on-chain on Ethereum.** The art is MS-DOS green with CRT scanlines. Cats evolve when you burn other cats into them, and 250 free-mint spots are earned through missions.

- Website: https://meowshell.com
- X: [@meowshellnft](https://x.com/meowshellnft)
- Status: **testnet only.** Live on Sepolia. **No mainnet contract yet.**

> This repository contains the contract in `contracts/`, the docs in `docs/`, and a Merkle proof checker in `tools/`. It does not contain the website, the missions database, or a snapshot list. If a doc and the contract disagree, `contracts/src/Meowshell.sol` is right. Please open an issue.

## At a glance

| | |
|---|---|
| Standard | ERC-721 + ERC-2981 (royalties), built on [Solady](https://github.com/vectorized/solady) |
| Contract | `contracts/src/Meowshell.sol` (single contract, Solidity 0.8.28, no proxy) |
| Art storage | One SSTORE2 blob (`contracts/script/data/art.bin`, 16,261 bytes) holding 64 layers, the palette, a catalog of 2,222 unique trait packs, and English labels |
| Metadata | `tokenURI` returns `data:application/json;utf8,...` with a base64 SVG built on the fly. **No IPFS, no image host.** |
| Supply | `MAX_SUPPLY = 2222` (250 free / 1,111 allowlist / 750 public / 111 reserve) |
| Prices | Free / 0.003 ETH allowlist / 0.008 ETH public |
| Evolution | `burnForSparks(ids, target)`: 7 levels, from green to prism |
| Free list | Off-chain missions → snapshot → Merkle root on-chain → `mintFree(proof)` |
| Reveal | Commit to a future block hash, then anyone can call `lockShuffle()` |
| Tests | 32 Foundry tests in `contracts/`. Website tests are not in this repository |
| Audit | **None.** See [SECURITY.md](docs/SECURITY.md) |

![Cats rendered by the contract](docs/images/cats-rendered-onchain.png)

## Testnet deployment (Sepolia, chain id 11155111)

| | Address |
|---|---|
| Meowshell v8 | [`0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5`](https://sepolia.etherscan.io/address/0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5) ([Sourcify](https://repo.sourcify.dev/11155111/0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5)) |
| Art (SSTORE2) | `0x4f681ff6a762D4607460a22b2FCA8df55cffBd79` |

Tokens on Sepolia have no value. **Mainnet: not deployed.** Ignore any "Meowshell mainnet address" that isn't announced by [@meowshellnft](https://x.com/meowshellnft) and meowshell.com.

## Documentation

| Doc | What's inside |
|---|---|
| [ARCHITECTURE.md](docs/ARCHITECTURE.md) | How the contract, the art blob, the website and the database fit together |
| [CONTRACTS.md](docs/CONTRACTS.md) | Every public function, the constants, the mint phases, rendering and royalties |
| [EVOLUTION.md](docs/EVOLUTION.md) | Burn-to-evolve rules, sparks, the level table and supply math |
| [FREE-SPOTS-AND-PROOFS.md](docs/FREE-SPOTS-AND-PROOFS.md) | Missions, points, the snapshot, and how to verify a Merkle proof yourself |
| [SECURITY.md](docs/SECURITY.md) | Threat model, trust assumptions, owner powers, what is not audited, how to report a bug |

## Repository layout

```text
contracts/                          # Foundry project
├── src/Meowshell.sol               # the only contract (ERC721 + ERC2981 + Ownable, Solady)
├── test/                           # 32 tests: Meowshell.t.sol, Sparks.t.sol, MeasureV5.t.sol, fixtures/
├── script/                         # deploy scripts, merkle.py, export_v9.py, data/art.bin
├── lib/solady                      # submodule v0.1.27
├── lib/forge-std                   # submodule v1.17.0
└── foundry.toml                    # solc 0.8.28, via_ir, optimizer_runs 80
docs/                               # architecture, contracts, evolution, proofs, security
tools/verify-proof.mjs              # check one Merkle proof, or rebuild a root from addresses
.github/workflows/contracts.yml     # CI: forge build --sizes, forge test
```

The website (meowshell.com) is not in this repository. There is no snapshot list here. `tools/verify-proof.mjs` checks a proof you already have. It does not publish or store the free list.

## Reproduce the tests

```bash
git clone --recurse-submodules https://github.com/meowshellnft/meowshell.git
cd meowshell/contracts
forge test --gas-limit 500000000
```

Verify the art blob before any deployment:

```bash
sha256sum contracts/script/data/art.bin
# 0cb1b751fac0efcb3c39feb0c48da952cce40b6830451136d1e95d6d99cdd8ae  (16,261 bytes)
```

## License

The contract source is marked `SPDX-License-Identifier: MIT`.
