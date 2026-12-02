# Security

This page lays out what you have to trust, what you don't, and what hasn't been reviewed yet. It's based on the code as it stands today.

## Status

| | |
|---|---|
| Third-party audit | **None.** No external firm or reviewer has audited the contract or the website. |
| Mainnet | **Not deployed.** |
| Testnet | Sepolia v8 `0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5`. The source is verified on Sourcify (full match), and the verified `Meowshell.sol` is identical to `contracts/src/Meowshell.sol` in this repo. |
| Libraries | Solady (`ERC721`, `ERC2981`, `Ownable`, `SSTORE2`, `MerkleProofLib`, `SafeTransferLib`, `Base64`, `LibString`, `DynamicBufferLib`) |
| Tests | 32 Foundry tests in `contracts/`. Website tests are not in this repository |
| Code size | runtime 24,513 bytes, 63 bytes under the EIP-170 limit |

## What you don't have to trust (enforced by the contract)

- **The art and metadata are on-chain and permanent.** `setArt` works once. `tokenURI` makes no external calls and contains no external URLs.
- **The supply cap is fixed.** `MAX_SUPPLY = 2222` counts every token ever minted. Burned IDs are never reused.
- **Prices and wallet limits are constants.** Allowlist costs 0.003 ETH and public costs 0.008 ETH. The wallet limits are 1 free, 2 allowlist and 5 public.
- **Your cats are yours.** The owner has no function to transfer, burn, freeze or blocklist tokens. `burnForSparks` only burns cats owned by `msg.sender`.
- **Levels can't be edited.** `sparks` only changes inside `burnForSparks`.
- **Fair reveal.** Traits are assigned after the mint through `commitShuffle` (owner, future block) and `lockShuffle` (anyone). There's no function for setting a seed by hand.
- **Not upgradeable.** There's no proxy, no `delegatecall` and no `selfdestruct`.
- **Free list integrity.** Free and allowlist mints need a valid Merkle proof against the on-chain root. An unset (zero) root rejects everyone.

## What you do have to trust (owner powers)

The deployer becomes `owner` (Solady `Ownable`). The owner can:

| Power | Risk | Limit |
|---|---|---|
| `setMerkleRoots` at any time | the lists could be changed, even mid-phase | visible on-chain through the `MerkleRootsSet` event. The site warns when its root ≠ the on-chain root |
| `setSchedule` at any time | phases could be opened, closed or shifted | needs `0 < start ≤ freeEnd ≤ allowlistEnd ≤ publicEnd` |
| `mintReserve` | owner mints | max 111 before `Ended`. **After `Ended`, it can mint all unsold supply**, up to 2,222 in total |
| `setBurnFee` | the fee could be set very high, or to 0 | **no upper cap in the code** |
| `setRoyalty` | receiver and rate | up to 10,000 bps (Solady limit). Royalties under ERC-2981 are only honored if the marketplace chooses to |
| `withdraw(to)` | takes all ETH (mint sales and burn fees) | |
| `commitShuffle` | picks *when* the reveal block is | can't pick the block hash. If nobody calls `lockShuffle` within 256 blocks, the owner can commit again |
| Ownership transfer / renounce | | Solady `Ownable` |

**Recommendations already in the launch guide:** deploy from a hardware wallet (Ledger), consider moving ownership to a multisig (Safe) after setup, publish the snapshot list before setting roots, and only reveal after the mint (including the reserve) is done.

## Smaller contract-level notes

- **Reveal timing isn't enforced on-chain.** The contract doesn't force `commitShuffle` to wait until the mint ends. The launch guide says to do it after the mint. Until the reveal, `tokenURI` shows "Unrevealed".
- **Block-hash randomness.** The seed is `keccak256(blockhash(target), address(this), target)`. A block proposer could in theory withhold a block to re-roll it. That's an accepted, low-value risk for a cosmetic shuffle.
- **The shuffle is affine.** `(mul * (id-1) + off) % 2222` is a permutation, but neighboring token IDs follow a pattern. Once revealed it's fixed for everyone, so it gives no one an advantage after the reveal.
- **The catalog is public before the reveal.** Anyone can read all 2,222 trait packs with `catalogAt(i)`. They just can't know which token ID gets which pack until `lockShuffle`.
- **Burning is irreversible**, and the fee isn't refunded.
- **`burnFee` is in ETH, not dollars.** The owner adjusts it by hand.

## Off-chain trust (the website)

The missions contest runs on meowshell.com (Next.js on Vercel, SQLite/Turso database). This is the **most trusted** part of the system:

- **The points are in a private database**, not on-chain.
- **Most missions are auto-approved on submit** and then spot-checked. Memes are approved by hand. An admin can approve or reject claims.
- **Typed @handles** (no OAuth) can score at 25% without automatic account checks. The team can reject them.
- **Wallet linking is paste-only (no signature).** Someone could paste a wallet they don't control. That only gives the spot to that wallet, but you should know there's no proof of ownership.
- **The snapshot is built by an admin action** (rank → top 250 / next 1,111 → Merkle tree). The ranking code and the snapshot list are not in this repository. `tools/verify-proof.mjs` checks one proof against a root you already have. It does not publish the list. To fully check the result, the list itself has to be published (see the recommendations below).

Site protections on meowshell.com (that website code is not in this repository):

- X OAuth 2.0 with PKCE and read-only scopes (`users.read tweet.read`). The access token is used once and not stored.
- HMAC-signed httpOnly session cookies. `SESSION_SECRET` is required in production.
- Same-origin checks on state-changing API routes. Rate limits on handle login, mission submits, uploads and wallet linking.
- Mock logins and demo data are disabled when `NODE_ENV=production`.
- Meme uploads are capped at 400 KB, and SVG uploads are rejected.
- The site has no private key and never sends transactions. Every mint or burn is signed in your own wallet.
- The website pins its contract addresses in its own config. That file is not in this repository. An environment variable on the site can't point it at a different contract.

## Known gaps (being worked on)

1. No third-party audit.
2. The full snapshot list (address + points) is not in this repository, and it isn't published automatically. `/api/proofs` returns the roots and one address's proof, but not the whole list.
3. The off-chain scoring depends on the operator's honesty and review.
4. No mainnet deployment yet. Ownership hasn't been moved to a multisig.

## Phishing warning

- **There is no mainnet contract yet.** Any "Meowshell mint" link or address that isn't announced on [@meowshellnft](https://x.com/meowshellnft) **and** meowshell.com is fake.
- The free mint costs **0 ETH** (gas only). Nobody from the project will ask for your seed phrase or private key, or DM you first with a mint link.
- The site never asks you to sign anything to join the missions.

## Reporting a vulnerability

Please **don't** open a public issue for security bugs.

- Use GitHub's **private vulnerability reporting** ("Security" tab → "Report a vulnerability") on this repository, or
- DM [@meowshellnft](https://x.com/meowshellnft) on X and ask for a private channel.

Include the affected file or function, the steps to reproduce, and the impact. Please give us reasonable time to fix the issue before you disclose it. There's no paid bug bounty right now.
