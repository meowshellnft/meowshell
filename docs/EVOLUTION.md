# Burn-to-evolve

Every Meowshell mints at **level 0 (green)**. To level a cat up, you burn other cats you own into it. Burns are permanent, so every evolution makes the collection smaller.

![Levels rendered on-chain](images/levels-onchain.png)
*One catalog pack at levels 0–6. This is real output of `renderSVG(packed, level)` on the Sepolia v8 contract.*

## The function

```solidity
function burnForSparks(uint256[] calldata ids, uint256 target) external payable {
    if (msg.value != burnFee) revert WrongPrice();
    if (ids.length == 0) revert InvalidQty();
    if (ownerOf(target) != msg.sender) revert NotTokenOwner();
    uint256 add;
    for (uint256 i; i < ids.length; ++i) {
        uint256 id = ids[i];
        if (id == target) revert SelfBurn();
        if (ownerOf(id) != msg.sender) revert NotTokenOwner();
        add += 1 + sparks[id];
        delete sparks[id];
        _burn(id);
    }
    burnedCount += ids.length;
    uint256 t = sparks[target] + add;
    sparks[target] = t;
    emit Sparked(target, ids.length, t);
}
```

The rules, straight from the code:

- You must own the `target` **and** every cat in `ids`. You can't burn someone else's cat.
- The target can't be in its own burn list (`SelfBurn`).
- Each burned cat adds **1 spark + the sparks it was carrying** to the target. Its sparks move over and are never lost.
- You need at least one cat to burn (`InvalidQty`).
- `msg.value` must be exactly `burnFee`. The default is `0.0006 ether`, and it's **one fee per transaction**, no matter how many cats you burn. The owner can change it with `setBurnFee` (to any value, including 0). Fees stay in the contract and are withdrawn by the owner with `withdraw(to)`.
- Sparks are stored per token ID (`sparks[id]`). **When a cat is sold or transferred, its level goes with it.**
- The owner has no function to edit sparks or levels.

## Levels

```solidity
/// @notice Level of a token: 0 = green (mint). Levels 1..6 at 1, 2, 4, 8, 16, 32 sparks.
function levelOf(uint256 id) public view returns (uint256 l) {
    uint256 s = sparks[id];
    while (l < 6 && s >= (1 << l)) { unchecked { ++l; } }
}
```

| Level | Name | Body color (from `_TINTS`) | Sparks needed | Fewest cats used (target + burned) | Using only "burn 2 of a level" |
|---|---|---|---|---|---|
| 0 | Green | `#33ff66` | 0 | 1 | 1 green |
| 1 | Blue | `#4da6ff` | 1 | 2 | 2 greens |
| 2 | White | `#eef3ff` | 2 | 3 | 4 greens |
| 3 | Red | `#ff4040` | 4 | 5 | 8 greens |
| 4 | Pink | `#ffa3d1` | 8 | 9 | 16 greens |
| 5 | Gold | `#ffd84d` | 16 | 17 | 32 greens |
| 6 | Prism | bands of gold `#ffd84d`, magenta `#ff4fd8`, cyan `#33e6ff`, violet `#9a6bff` | 32 | 33 | 64 greens |

Level 6 is the maximum. Sparks can keep growing past 32, but the level stays at 6.

### Two ways to read it

- **The pair rule (simple):** burn one cat of level *L* into another cat of level *L*, and the result is always level *L+1*. A level-*L* cat (L ≥ 1) has at least 2^(L−1) sparks, so the target ends up with at least 2^(L−1) + 1 + 2^(L−1) = 2^L + 1 sparks, which is always enough for the next level. Two greens make a blue, two blues make a white, and so on.
- **The spark count (exact):** a cat's sparks always equal the total number of cats that were burned into it, directly or indirectly. Burning 1 green into a blue (1 + 1 = 2 sparks) also makes a white. The table shows the fewest cats needed for each level.

![Two greens become a blue, two blues become a white](images/burn-to-evolve-merge.png)
*Illustration of the pair rule (animation frame, not contract output).*

![Two greens merged into one blue](images/burn-two-greens-one-blue.jpg)
*Two greens burned together leave one blue, and the collection is one cat smaller (illustration).*

## What a level changes

The level only changes **colors**. It never changes the shape:

- Level 0 renders exactly like the original green art.
- Levels 1–5: body greens take the level color, and each trait group picks one of the colors unlocked so far (0…level), seeded by the cat's trait pack.
- Level 6 (prism): the body is split into hue bands based on brightness.
- The metadata gets an extra attribute: `{"trait_type":"Level","value":N}`.

## Supply math

- `MAX_SUPPLY = 2222` is the lifetime limit on **mints**. `_mintTo` counts every token ever minted, including burned ones, so burns never make room for new mints.
- Burned IDs are never minted again (`testMintAfterBurnUsesFreshIds`).
- `totalSupply()` returns `minted − burnedCount`.

Once minting is over, every burn shrinks the circulating supply for good. The one way supply can still go *up* is the mint itself. If the public sale doesn't sell out, the owner can mint the unsold remainder with `mintReserve` after the `Ended` phase (see [CONTRACTS.md](CONTRACTS.md) and [SECURITY.md](SECURITY.md)).

## Verified by tests

`test/Sparks.t.sol`:

- `testLevelThresholds`: sparks 1→L1, 2→L2, 3→L2, 4→L3, 5→L3, 6→L3, 32→L6, and the supply drops by 32.
- `testSparksCarryOver`: burning a cat that has 3 sparks gives the target 4.
- `testBurnReverts`: can't burn someone else's cat, can't target someone else's cat, can't burn the target into itself.
- `testLevelRecolorsAndMetadata`: the SVG turns blue at L1 and the `Level` attribute shows up in `tokenURI`.
- `testAllLevelsRenderForManyCats`, `testBurnFeeDefaultAndExactValue`, `testSetBurnFeeOnlyOwnerAndZero`, `testBurnFeesWithdrawToTreasury`, `testMintAfterBurnUsesFreshIds`.

## Try it on testnet

On Sepolia (`0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5`) you can preview any level without burning anything:

```bash
P=$(cast call 0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5 "catalogAt(uint256)(uint32)" 181 --rpc-url https://ethereum-sepolia-rpc.publicnode.com | awk '{print $1}')
cast call 0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5 "renderSVG(uint32,uint256)(string)" $P 6 --rpc-url https://ethereum-sepolia-rpc.publicnode.com
```
