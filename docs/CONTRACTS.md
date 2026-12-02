# Contracts

Source: `src/Meowshell.sol`. It is a single contract that inherits Solady's `ERC721`, `ERC2981` and `Ownable`. There is no proxy and no `delegatecall` or `selfdestruct`. Name `Meowshell`, symbol `MEOW`. Token IDs start at 1.

## Constants (cannot be changed)

```solidity
uint256 public constant MAX_SUPPLY = 2222;
uint256 public constant RESERVE = 111;
uint256 public constant FREE_ALLOC = 250;
uint256 public constant ALLOWLIST_ALLOC = 1111;
uint256 public constant PUBLIC_ALLOC = 750;

uint256 public constant ALLOWLIST_PRICE = 0.003 ether;
uint256 public constant PUBLIC_PRICE = 0.008 ether;

uint256 public constant FREE_WALLET_LIMIT = 1;
uint256 public constant ALLOWLIST_WALLET_LIMIT = 2;
uint256 public constant PUBLIC_WALLET_LIMIT = 5;

uint96 public constant ROYALTY_BPS = 500;
```

`ROYALTY_BPS` is only the **default** set in the constructor. The owner can change royalties with `setRoyalty`.

## Mint phases

`phase()` is calculated from four owner-set timestamps (`setSchedule(start, freeEnd, allowlistEnd, publicEnd)`):

| Phase | When | Function | Rules |
|---|---|---|---|
| `Closed` | `start == 0` or before `start` | none (except reserve) | |
| `Free` | `start ≤ now < freeEnd` | `mintFree(bytes32[] proof)` | Merkle proof against `freeRoot`, 1 per wallet, at most 250 in total |
| `Allowlist` | `freeEnd ≤ now < allowlistEnd` | `mintAllowlist(proof, qty)` | proof against `allowlistRoot`, 0.003 ETH each, at most 2 per wallet |
| `Public` | `allowlistEnd ≤ now < publicEnd` | `mintPublic(qty)` | 0.008 ETH each, at most 5 per wallet |
| `Ended` | after `publicEnd` | | |

**Rollover.** Unused free spots go to the allowlist cap, and unused allowlist spots go to the public cap:

```solidity
function allowlistCap() public view returns (uint256) {
    return ALLOWLIST_ALLOC + (FREE_ALLOC - mintedFree());
}
function publicCap() public view returns (uint256) {
    return PUBLIC_ALLOC + (ALLOWLIST_ALLOC + FREE_ALLOC - mintedFree() - mintedAllowlist());
}
```

**Reserve.** `mintReserve(to, qty)` is owner-only. It's capped at 111 **until the phase is `Ended`**. After that, the owner can mint any unsold supply, up to the hard cap of 2,222:

```solidity
if (phase() != Phase.Ended) {
    if (mintedReserve() + qty > RESERVE) revert AllocExceeded();
}
_mintTo(to, qty, 224);
```

**Hard cap.** Every mint goes through `_mintTo`, which counts *minted* tokens (burned ones included):

```solidity
uint256 supply = uint16(_mintCounts >> 160);
if (supply + qty > MAX_SUPPLY) revert SoldOut();
```

So burns never free up room for new mints, and burned IDs are never reused (tested in `testMintAfterBurnUsesFreshIds`).

## Merkle check

```solidity
function _verify(bytes32 root, bytes32[] calldata proof, address account) internal pure returns (bool) {
    if (root == bytes32(0)) return false;
    return MerkleProofLib.verifyCalldata(proof, root, keccak256(abi.encodePacked(account)));
}
```

The leaf is `keccak256(abi.encodePacked(msg.sender))`, which hashes the 20-byte address. Pairs are sorted, as Solady expects. An unset (zero) root always fails. See [FREE-SPOTS-AND-PROOFS.md](FREE-SPOTS-AND-PROOFS.md).

## Burn & levels

`burnForSparks(uint256[] ids, uint256 target)`, `sparks(id)`, `levelOf(id)`, `burnedCount()`, `burnFee()`, `setBurnFee(fee)`. See [EVOLUTION.md](EVOLUTION.md).

`totalSupply()` = minted − `burnedCount`.

## Reveal (fair shuffle)

```solidity
function commitShuffle(uint32 delayBlocks) external onlyOwner { ... shuffleRevealBlock = block.number + delayBlocks; }
function lockShuffle() external { ... bytes32 h = blockhash(target); _installShuffle(uint256(keccak256(abi.encodePacked(h, address(this), target)))); }
```

- The owner commits to a block **in the future** (`delayBlocks ≥ 1`).
- After that block is mined, **anyone** can call `lockShuffle()` while its hash is still available (256 blocks).
- `_installShuffle` derives `mul` (coprime with 2,222) and `off`, so `shuffleOf` is a true permutation of the 2,222 catalog slots (tested in `testShuffleIsBijection`).
- After the lock, `commitShuffle` and `lockShuffle` both revert with `ShuffleLocked`. The shuffle can never change again.
- If nobody calls `lockShuffle` within 256 blocks, the owner can commit again.
- There is no function for setting a seed by hand. An older `setShuffle` was removed.

## Rendering / views

| Function | Returns |
|---|---|
| `tokenURI(id)` | on-chain JSON + base64 SVG ("Unrevealed" placeholder before `lockShuffle`) |
| `renderSVGOf(id)` | SVG of a token at its current level |
| `renderSVG(uint32 packed, uint256 lvl)` | SVG of any catalog pack at any level 0–6 |
| `catalogAt(i)` / `packedTraits(id)` / `fields(packed)` | the raw trait data |
| `contractURI()` | collection JSON (name, description, `external_link`) |
| `artPointer()` | address of the SSTORE2 art contract |

## Owner-only functions

| Function | Effect | Limits in the code |
|---|---|---|
| `setArt(bytes)` | uploads the art | **once only** |
| `setMerkleRoots(free, allowlist)` | sets the list roots | can be called at any time and emits `MerkleRootsSet` |
| `setSchedule(...)` | sets the phase timestamps | needs `0 < start ≤ freeEnd ≤ allowlistEnd ≤ publicEnd`. Can be called at any time |
| `setRoyalty(receiver, bps)` | ERC-2981 royalty | Solady caps it at 10,000 bps. No lower cap |
| `setBurnFee(wei)` | fee per burn transaction | **no upper cap**. 0 is allowed |
| `withdraw(to)` | sends the whole ETH balance (mint + burn fees) | `to ≠ 0` |
| `mintReserve(to, qty)` | owner mint | 111 until `Ended`, then up to `MAX_SUPPLY` |
| `commitShuffle(delay)` | starts the reveal | only before the lock |
| `transferOwnership` / `renounceOwnership` / ownership handover | from Solady `Ownable` | |

**The owner has no function to:** change the art after `setArt`, change prices, caps, wallet limits or `MAX_SUPPLY`, move or burn tokens they don't own, edit `sparks` or levels, pause or blocklist transfers, or upgrade the code.

## Events

`ArtSet`, `ShuffleSet`, `ShuffleCommitted`, `MerkleRootsSet`, `ScheduleSet`, `Withdraw`, `Sparked`, plus the standard ERC-721 `Transfer` and `Approval` events.

## Tests (`forge test`, 32 passing)

`test/Meowshell.t.sol`: `testSetArtOnce`, `testCatalogSizeAndUniqueness` (2,222 unique packs), `testShuffleIsBijection`, `testFixturesMatchOnChainSvg` (12 SVGs byte for byte), `testTokenURIEnglishAndContractURI`, `testMintedPacksAreUnique`, `testFreePhaseRequiresProofAndLimit`, `testAllowlistPriceAndLimit`, `testPublicWalletLimitAndPrice`, `testReserveCapBeforeEndThenRollover`, `testRolloverFreeIntoAllowlist`, `testWrongPhase`, `testWithdrawAndRoyalty`, `testShuffleCommitRevealAndLockedMint`, `testSupportsInterface`, and more.

`test/Sparks.t.sol`: `testLevelThresholds`, `testSparksCarryOver`, `testBurnReverts`, `testLevelRecolorsAndMetadata`, `testAllLevelsRenderForManyCats`, `testRuntimeSizeUnderLimit`, `testMintAfterBurnUsesFreshIds`, `testBurnFeeDefaultAndExactValue`, `testSetBurnFeeOnlyOwnerAndZero`, `testBurnFeesWithdrawToTreasury`.

## Deployments

| Network | Address | Status |
|---|---|---|
| Sepolia | `0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5` | v8, verified on Sourcify (match) |
| Ethereum mainnet | — | **not deployed** |
