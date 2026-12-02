# Free spots, points, snapshot and Merkle proofs

The 250 free mints (and the 1,111 allowlist spots) come from a **missions contest on meowshell.com**. The contest itself runs off-chain. Its result is committed on-chain as a Merkle root, so anyone can check who is on the list.

## 1. Who can play

| Account type | How | Gate | Points |
|---|---|---|---|
| Verified X account | X OAuth 2.0 + PKCE, read-only scopes `users.read tweet.read` | at least 90 days old **and** at least 30 followers, checked at login (`src/lib/eligibility.ts`) | 100% |
| Typed @handle | type a handle, no OAuth | none automatic. It can play and score while pending, and the team can reject it if it doesn't meet the same gate. If the real owner later signs in with X, the typed record is replaced | 25% (`UNVERIFIED_POINT_SCALE = 0.25`, minimum 1 per mission) |

Each account links **one wallet** by pasting an address. No signature is required, and the site never connects to your wallet for this. A wallet can't be linked to two active accounts. You can change your wallet **until the snapshot is published**. After that it's locked (`walletLinkDecision` in `src/lib/accounts.ts`). Changing your wallet keeps your original link time, so it can't be used to win a tie-break.

## 2. Missions and points (`src/lib/points.ts`)

```ts
export const POINTS = {
  wallet: 0, follow: 10, firstpost: 30, dropwallet: 30, share: 15, like: 10,
  comment: 20, quote: 25, repost: 15, tag: 8, meme: 50, referral: 15,
} as const;
```

| Mission | Points (verified) | Limit |
|---|---|---|
| Link wallet | 0 (required) | 1 |
| Follow @meowshellnft | 10 | 1 |
| First post (like, repost, reply with wallet) | 30 | 1 |
| Drop your wallet | 30 | 1 |
| Share your cat (from /generate) | 15 | 1 |
| Like the launch post | 10 | 1 |
| Original comment | 20 | 1 |
| Quote **or** repost | 25 or 15 | only the higher one counts |
| Tag a friend | 8 each | max 2 |
| Meme | 50 | 1, always reviewed by hand |
| Valid referral | 15 each | max 5. Only counts when the referred account passes the X gate and links a wallet |

The maximum is 281 points for a verified account (`MAX_POINTS`).

**Approval.** Every mission except the meme is **auto-approved when you submit** a valid proof link (`autoApprovesOnSubmit`). The team can still reject any claim after spot-checking it. Memes stay pending until someone approves them. Submissions are rate-limited (12 per hour per account).

**No continuous X API polling.** An optional one-time "recheck finalists" can run before the snapshot, but only if an operator sets an API token.

## 3. Ranking and the snapshot

```ts
export function rankEntrants(rows: Entrant[]) {
  return rows
    .filter((row) => row.points > 0 && row.address)
    .slice()
    .sort((a, b) => {
      if (b.points !== a.points) return b.points - a.points;          // more points first
      if (a.linkedAt !== b.linkedAt) return a.linkedAt < b.linkedAt ? -1 : 1; // earlier wallet link
      if (a.userId !== b.userId) return a.userId < b.userId ? -1 : 1;  // then account id
      return 0;
    });
}
// splitLists: free = ranked[0..250), allowlist = ranked[250..1361)
```

- Accounts with zero points, no wallet, or a flagged status are left out.
- **Top 250 → free list. The next 1,111 → allowlist.** A wallet can't be on both lists (`buildProofBook` throws an error if it is).
- When the admin builds the proof book, the snapshot is marked as published and wallets are locked.
- The public leaderboard (`/api/leaderboard`) shows the top 100 by username and points.

## 4. Merkle tree (`src/lib/merkle.ts`)

| | |
|---|---|
| Leaf | `keccak256(abi.encodePacked(address))`, the 20-byte address with no padding |
| Leaf order | addresses de-duplicated, then leaves **sorted ascending by hash** |
| Pair hash | `keccak256(abi.encodePacked(min(a,b), max(a,b)))`, sorted pairs as in Solady `MerkleProofLib` |
| Odd node | **paired with itself** |

The contract checks the proof like this:

```solidity
MerkleProofLib.verifyCalldata(proof, root, keccak256(abi.encodePacked(account)))
```

The owner then calls `setMerkleRoots(freeRoot, allowlistRoot)`, which emits a `MerkleRootsSet` event. The site serves proofs at `GET /api/proofs?address=0x…`, and the mint page **won't send a free or allowlist mint if the site's root differs from the on-chain root**.

## 5. Verify it yourself

You'll need Node 18+ and `viem` (`npm i viem`), or Foundry's `cast`.

### a) Get your proof from the site

```bash
curl "https://meowshell.com/api/proofs?address=0xYOUR_WALLET"
# → {"freeRoot":"0x…","allowlistRoot":"0x…","generatedAt":"…","counts":{…},"list":"free","proof":["0x…", …]}
```

### b) Read the root stored on the contract

```bash
cast call <MEOWSHELL_ADDRESS> "freeRoot()(bytes32)" --rpc-url <RPC>
cast call <MEOWSHELL_ADDRESS> "allowlistRoot()(bytes32)" --rpc-url <RPC>
```

The roots from (a) and (b) must be identical. (There's no mainnet address yet. Use only the address announced by @meowshellnft and meowshell.com.)

### c) Check the proof locally

[`tools/verify-proof.mjs`](../tools/verify-proof.mjs):

```bash
node tools/verify-proof.mjs 0xYOUR_WALLET 0xFREE_ROOT '["0x…","0x…"]'
# VALID: proof matches root
```

### d) Rebuild the whole root from the published list

Once the snapshot list is published, put one address per line in a file and run:

```bash
node tools/verify-proof.mjs --rebuild free-addresses.txt
# root 0x…   ← must equal freeRoot() on the contract
```

We tested this script against the site's `buildTree` on random lists of 1, 2, 3, 5, 7 and 250 addresses. It produced the same root every time, and each proof checked out.

### e) Or ask the contract directly

During the free phase, you can simulate `mintFree(proof)` from your address with `cast call --from 0xYOUR_WALLET`. It reverts with `InvalidProof` if the proof is wrong.

## 6. Current status

- **The snapshot hasn't been taken yet.** `GET https://meowshell.com/api/proofs` currently returns zero roots and zero counts.
- No roots have been set on a mainnet contract, because there is no mainnet contract yet.

## 7. What the Merkle root proves, and what it doesn't

It **proves** that the list committed on-chain is exactly the set of wallets that can mint free or allowlist. Nobody can mint free without being in that tree, and the tree can't change without a public `setMerkleRoots` transaction.

It **doesn't prove** that the points were counted fairly. That part happens off-chain: the site's database, auto-approval with manual spot-checks, and judgment calls on typed handles. See [SECURITY.md](SECURITY.md).
