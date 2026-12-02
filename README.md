# Meowshell

![Meowshell](docs/images/meowshell-banner.png)

**2,222 pixel cats, fully on-chain on Ethereum.** The art is MS-DOS green with CRT scanlines. Cats evolve when you burn other cats into them, and 250 free-mint spots are earned through missions.

- Website: https://meowshell.com
- X: [@meowshellnft](https://x.com/meowshellnft)
- Status: **testnet only.** Live on Sepolia. **No mainnet contract yet.**

> This repository documents how the project works, based on the actual source code. Every function name and code excerpt below is copied from the code. If a doc and the code ever disagree, the code is right. Please open an issue.

## At a glance

| | |
|---|---|
| Standard | ERC-721 + ERC-2981 (royalties), built on [Solady](https://github.com/vectorized/solady) |
| Contract | `src/Meowshell.sol` (single contract, Solidity 0.8.28, no proxy) |
| Art storage | One SSTORE2 blob (`script/data/art.bin`, 16,261 bytes) holding 64 layers, the palette, a catalog of 2,222 unique trait packs, and English labels |
| Metadata | `tokenURI` returns `data:application/json;utf8,...` with a base64 SVG built on the fly. **No IPFS, no image host.** |
| Supply | `MAX_SUPPLY = 2222` (250 free / 1,111 allowlist / 750 public / 111 reserve) |
| Prices | Free / 0.003 ETH allowlist / 0.008 ETH public |
| Evolution | `burnForSparks(ids, target)`: 7 levels, from green to prism |
| Free list | Off-chain missions → snapshot → Merkle root on-chain → `mintFree(proof)` |
| Reveal | Commit to a future block hash, then anyone can call `lockShuffle()` |
| Tests | 32 Foundry tests (contract) and 114 Vitest + 3 Python tests (site), all passing |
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
meowshell-contract/                 # Foundry project
├── src/
│   └── Meowshell.sol               # the only contract (ERC721 + ERC2981 + Ownable, Solady)
├── test/
│   ├── Meowshell.t.sol             # 21 tests: catalog, shuffle, SVG fixtures, mint phases, royalty
│   ├── Sparks.t.sol                # 10 tests: burn/levels/fee
│   ├── MeasureV5.t.sol             # gas report
│   └── fixtures/                   # 12 reference SVGs + samples.json
├── script/
│   ├── Deploy.s.sol                # Sepolia/test deploy
│   ├── DeployMainnet.s.sol         # mainnet: constructor + setArt only, signer from CLI (Ledger)
│   ├── merkle.py                   # standalone Merkle builder (see note in FREE-SPOTS doc)
│   ├── export_v9.py                # writes script/data/art.bin
│   └── data/art.bin                # the art blob (SHA-256 0cb1b751…d8ae)
├── foundry.toml                    # solc 0.8.28, via_ir, optimizer_runs 80
└── .github/workflows/test.yml      # CI: fmt, build --sizes, test

meowshell-site/                     # Next.js app (meowshell.com, hosted on Vercel)
├── src/app/                        # pages: /, /missions, /leaderboard, /mint, /rules, /generate, /testnet
├── src/app/api/                    # auth (X OAuth), wallet, missions, leaderboard, proofs, team-only review routes
├── src/lib/points.ts               # mission points, ranking, free/allowlist split
├── src/lib/merkle.ts               # Merkle tree + proof book (viem)
├── src/lib/sparks.ts               # mirrors levelOf() for the burn UI
├── src/lib/db.ts                   # SQLite / Turso (libsql) schema and queries
├── scripts/merkle.py               # Python Merkle builder (tested against merkle.ts)
└── tests/                          # Vitest suites (points, merkle, accounts, security, sparks, ...)
```

## Reproduce the tests

```bash
# contract
cd meowshell-contract
forge test            # 32 tests

# site
cd meowshell-site
npm install
npm test              # vitest (114) + python Merkle test (3)
```

Verify the art blob before any deployment:

```bash
sha256sum script/data/art.bin
# 0cb1b751fac0efcb3c39feb0c48da952cce40b6830451136d1e95d6d99cdd8ae  (16,261 bytes)
```

## License

The contract source is marked `SPDX-License-Identifier: MIT`.
