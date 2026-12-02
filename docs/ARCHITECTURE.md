# Architecture

Meowshell has two parts:

1. **On-chain (trustless):** one Solidity contract, `Meowshell.sol`, plus one SSTORE2 data contract that holds the art. Minting, burning, levels, rendering, royalties and the reveal all happen here.
2. **Off-chain (trusted):** the meowshell.com website (Next.js on Vercel) and its database. These run the missions contest that produces the free list and the allowlist. They also give you a UI for minting and burning.

```text
                ┌───────────────────────────── Ethereum ─────────────────────────────┐
                │                                                                    │
  wallet ──────►│  Meowshell.sol (ERC721 + ERC2981 + Ownable, Solady)                 │
  mintFree /    │   ├─ mint phases (schedule), wallet limits, prices (constants)      │
  mintAllowlist │   ├─ freeRoot / allowlistRoot  ◄── set by owner after snapshot      │
  mintPublic /  │   ├─ burnForSparks → sparks[id] → levelOf(id)                       │
  burnForSparks │   ├─ commitShuffle / lockShuffle (future block hash)                │
                │   └─ tokenURI → reads art blob → composes 40×40 canvas → SVG + JSON │
                │                      │                                             │
                │                      ▼                                             │
                │   SSTORE2 art contract (16,261 bytes, written once by setArt)       │
                └────────────────────────────────────────────────────────────────────┘
                                       ▲ reads (viem/wagmi)
                ┌──────────── meowshell.com (Next.js, Vercel) ────────────┐
  X account ───►│  X OAuth 2.0 (read-only scopes) or typed @handle        │
                │  missions → submissions → points (src/lib/points.ts)    │
                │  leaderboard (top 100 usernames + points)               │
                │  admin: review, snapshot CSV, build roots + proofs      │
                │  /api/proofs?address=0x… → { root, list, proof }        │
                │  DB: SQLite file or Turso (libsql)                      │
                └─────────────────────────────────────────────────────────┘
```

## On-chain

### One contract, one art blob

- `setArt(bytes)` checks the blob (magic bytes `MSH9`, 64 layers, a catalog of exactly 2,222 × 4 bytes) and writes it with `SSTORE2.write`. It **can only be called once** (`ArtAlreadySet`).
- The blob holds the palette, an invert map, iris colors, 64 layers (stored either as a bounding box or run-length encoded), a catalog of 2,222 `uint32` "packs" (one per cat, mixed-radix encoded traits), and the English trait labels.
- Minting **doesn't store traits**. A token's catalog slot comes from `shuffleOf(tokenId) = (mul * (tokenId - 1) + off) % 2222`, where `mul` and `off` are set once by `lockShuffle()`.

### Rendering (`tokenURI`)

1. Before the reveal (`_shuffle == 0`), `tokenURI` returns an "Unrevealed" placeholder SVG with a `?`.
2. After the reveal, it reads the blob, decodes the pack into 11 fields (background, clothing, eyes, hat, hair, mouth, accessory, collar, prop, glasses, tier), stacks the layers on a 40×40 canvas, and tints the colors by level.
3. It writes an SVG with `viewBox="0 0 40 40"` and `shape-rendering="crispEdges"`. Each color is a `<pattern>` with a darker 0.1-pixel line at the bottom, which creates the scanline look. Runs of same-colored pixels are merged into rectangles to keep the output small.
4. It returns `data:application/json;utf8,{...}` with `image` and `animation_url` both set to `data:image/svg+xml;base64,...`, plus the trait attributes and a numeric `Level`.

There are no external URLs in the token metadata. `contractURI()` is on-chain too. Its only link is `external_link: https://meowshell.com`.

## Off-chain (website)

| Piece | File(s) | Notes |
|---|---|---|
| Login | `src/app/api/auth/x/*`, `src/lib/x.ts` | X OAuth 2.0 + PKCE, scopes `users.read tweet.read`. The access token reads the profile once and is not stored. |
| Typed handle | `src/app/api/auth/handle/route.ts` | Sign in by typing an @handle, with no OAuth. Earns 25% points (`UNVERIFIED_POINT_SCALE`). |
| Eligibility | `src/lib/eligibility.ts` | OAuth accounts need to be at least 90 days old with at least 30 followers. |
| Wallet | `src/app/api/wallet/link/route.ts` | You paste an address. One wallet per account. It can be changed until the snapshot is published. |
| Missions & points | `src/lib/points.ts`, `src/app/api/missions/route.ts` | Proof links. Most missions auto-approve, and memes wait for manual review. |
| Leaderboard | `src/app/api/leaderboard/route.ts` | Public top 100 (rank, username, points, track). |
| Snapshot & proofs | admin API routes, `src/lib/merkle.ts`, `src/lib/proof-store.ts` | Builds the proof book and stores it in the DB. |
| Public proofs | `src/app/api/proofs/route.ts` | Read-only. Returns the roots, the counts and the proof for one address. |
| Mint & burn UI | `src/components/mint-panel.tsx`, `burn-panel.tsx` | Reads the contract with wagmi/viem. Won't mint if the site root ≠ the on-chain root. |
| Session | `src/lib/session.ts` | HMAC-signed httpOnly cookie. Production requires `SESSION_SECRET`. |
| DB | `src/lib/db.ts` | Tables: `users`, `submissions`, `nonces`, `rate_limits`, `meme_blobs`, `proof_books`, `generator_claims`, `generator_x_claims`, `settings`. |

The site never holds a private key and never sends transactions for you. Every mint or burn is signed in your own wallet.

## Build & deploy settings (contract)

`foundry.toml`: `solc = "0.8.28"`, `optimizer = true`, `optimizer_runs = 80`, `via_ir = true`, `bytecode_hash = "none"`, `cbor_metadata = false`. The runtime is 24,513 bytes (63 bytes under the EIP-170 limit).

The mainnet script `script/DeployMainnet.s.sol` doesn't read any private key. The signer comes from the CLI (`--ledger`). It sends exactly two transactions: `new Meowshell()` (no constructor arguments) and `setArt(art.bin)`. It checks `art.length == 16261` first.
