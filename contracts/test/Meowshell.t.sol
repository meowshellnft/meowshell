// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test, console2} from "forge-std/Test.sol";
import {Meowshell} from "../src/Meowshell.sol";
import {ERC721} from "solady/tokens/ERC721.sol";
import {Base64} from "solady/utils/Base64.sol";

contract MeowshellTest is Test {
    Meowshell internal art;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal carol = address(0xCA401);

    bytes32[] internal emptyProof;

    uint32 internal constant NAKED = 2217604;
    uint256 internal constant SHUFFLE_SEED = 20261130;

    mapping(uint32 => bool) private seenPack;
    mapping(uint256 => bool) private seenIndex;

    function setUp() public {
        art = new Meowshell();
        bytes memory blob = vm.readFileBinary("script/data/art.bin");
        art.setArt(blob);
        art.commitShuffle(1);
        vm.roll(block.number + 2);
        art.lockShuffle();
        vm.deal(alice, 10 ether);
        vm.deal(bob, 10 ether);
        vm.deal(carol, 10 ether);
    }

    function _setPhase(Meowshell.Phase p) internal {
        uint64 t = uint64(block.timestamp);
        if (p == Meowshell.Phase.Closed) {
            art.setSchedule(t + 1 days, t + 2 days, t + 3 days, t + 4 days);
        } else if (p == Meowshell.Phase.Free) {
            art.setSchedule(t, t + 1 days, t + 2 days, t + 3 days);
        } else if (p == Meowshell.Phase.Allowlist) {
            art.setSchedule(t, t, t + 1 days, t + 2 days);
        } else if (p == Meowshell.Phase.Public) {
            art.setSchedule(t, t, t, t + 1 days);
        } else {
            art.setSchedule(t, t, t, t);
        }
    }

    function _rootFor(address account) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(account));
    }

    function _jsonOf(string memory uri) internal pure returns (string memory) {
        bytes memory raw = bytes(uri);
        // data:application/json;utf8,  or data:application/json;base64,
        if (_contains(uri, "data:application/json;utf8,")) {
            uint256 start = 27; // len("data:application/json;utf8,")
            bytes memory rest = new bytes(raw.length - start);
            for (uint256 i; i < rest.length; ++i) rest[i] = raw[start + i];
            return string(rest);
        }
        uint256 start = 29;
        bytes memory b64 = new bytes(raw.length - start);
        for (uint256 i; i < b64.length; ++i) {
            b64[i] = raw[start + i];
        }
        return string(Base64.decode(string(b64)));
    }

    function _contains(string memory hay, string memory needle) internal pure returns (bool) {
        bytes memory h = bytes(hay);
        bytes memory n = bytes(needle);
        if (n.length > h.length) return false;
        for (uint256 i; i <= h.length - n.length; ++i) {
            bool ok = true;
            for (uint256 j; j < n.length; ++j) {
                if (h[i + j] != n[j]) {
                    ok = false;
                    break;
                }
            }
            if (ok) return true;
        }
        return false;
    }

    function _two(uint256 n) internal pure returns (string memory) {
        if (n < 10) return string.concat("0", vm.toString(n));
        return vm.toString(n);
    }

    function _idx(uint256 i, string memory field) internal pure returns (string memory) {
        return string.concat("[", vm.toString(i), "]", field);
    }

    function testNameAndSymbol() public view {
        assertEq(art.name(), "Meowshell");
        assertEq(art.symbol(), "MEOW");
    }

    function testSetArtOnce() public {
        assertTrue(art.artPointer() != address(0));
        bytes memory blob = vm.readFileBinary("script/data/art.bin");
        vm.expectRevert(Meowshell.ArtAlreadySet.selector);
        art.setArt(blob);
    }

    function testPackRoundtrip() public view {
        // mixed-radix: bg=1, clothing=11, eyes=36, hat=10, hair=5, mouth=7,
        // acc=3, collar=5, prop=4, glasses=6, tier=4
        uint256 v = 1;
        v = v * 12 + 11;
        v = v * 37 + 36;
        v = v * 11 + 10;
        v = v * 6 + 5;
        v = v * 8 + 7;
        v = v * 4 + 3;
        v = v * 6 + 5;
        v = v * 5 + 4;
        v = v * 7 + 6;
        v = v * 5 + 4;
        uint8[11] memory f = art.fields(uint32(v));
        assertEq(f[0], 1);
        assertEq(f[1], 11);
        assertEq(f[2], 36);
        assertEq(f[3], 10);
        assertEq(f[4], 5);
        assertEq(f[5], 7);
        assertEq(f[6], 3);
        assertEq(f[7], 5);
        assertEq(f[8], 4);
        assertEq(f[9], 6);
        assertEq(f[10], 4);
    }

    function testCatalogSizeAndUniqueness() public {
        uint256 n = art.MAX_SUPPLY();
        uint256 nakedCount;
        uint256 coveringHair;
        uint256 tail;
        uint256 dual;
        uint256 peace;
        uint256 glassesN;
        for (uint256 i; i < n; ++i) {
            uint32 p = art.catalogAt(i);
            assertFalse(seenPack[p], "duplicate catalog pack");
            seenPack[p] = true;
            uint8[11] memory f = art.fields(p);
            uint8 hat = f[3]; uint8 hair = f[4]; uint8 acc = f[6]; uint8 glasses = f[9]; uint8 tier = f[10];
            if (p == NAKED) {
                ++nakedCount;
                assertEq(tier, 4, "naked is legendary");
            }
            if (hat == 1 || hat == 2 || hat == 3 || hat == 4 || hat == 5 || hat == 6 || hat == 10) {
                if (hair != 0) ++coveringHair;
            }
            if (acc == 1) ++peace;
            if (acc == 2) ++tail;
            if (acc == 3) ++dual;
            if (glasses != 0) ++glassesN;
        }
        assertEq(nakedCount, 1, "naked 1-of-1");
        assertEq(coveringHair, 0, "hair none under covering hats");
        assertEq(n, 2222);
        assertEq(tail + dual, 40);
        assertEq(peace, 104);
        assertEq(glassesN, 112);
    }

    function testShuffleIsBijection() public {
        uint256 n = art.MAX_SUPPLY();
        for (uint256 id = 1; id <= n; ++id) {
            uint256 i = art.shuffleOf(id);
            assertTrue(i < n);
            assertFalse(seenIndex[i], "shuffle collision");
            seenIndex[i] = true;
        }
    }

    function testFixturesMatchOnChainSvg() public view {
        string memory raw = vm.readFile("test/fixtures/samples.json");
        for (uint256 i; i < 12; ++i) {
            uint32 packed = uint32(vm.parseJsonUint(raw, _idx(i, ".packed")));
            string memory expected =
                vm.readFile(string.concat("test/fixtures/sample-", _two(i + 1), ".svg"));
            string memory got = art.renderSVG(packed, 0);
            assertEq(got, expected, string.concat("svg mismatch sample ", _two(i + 1)));
        }
    }

    function testTokenURIEnglishAndContractURI() public {
        _setPhase(Meowshell.Phase.Ended);
        art.mintReserve(alice, 1);
        string memory json = _jsonOf(art.tokenURI(1));
        assertTrue(_contains(json, '"name":"Meowshell #1"'), "token name");
        assertTrue(_contains(json, "fully on-chain collection of 2,222 unique cute cat busts"), "desc");
        assertTrue(_contains(json, '"trait_type":"Background"'));
        assertTrue(_contains(json, '"trait_type":"Clothing"'));
        assertTrue(_contains(json, '"trait_type":"Eyes"'));
        assertTrue(_contains(json, '"trait_type":"Headwear"'));
        assertTrue(_contains(json, '"trait_type":"Hair"'));
        assertTrue(_contains(json, '"trait_type":"Mouth"'));
        assertTrue(_contains(json, '"trait_type":"Accessory"'));
        assertTrue(_contains(json, '"trait_type":"Collar"'));
        assertTrue(_contains(json, '"trait_type":"Prop"'));
        assertTrue(_contains(json, '"trait_type":"Glasses"'));
        assertTrue(_contains(json, '"trait_type":"Rarity"'));
        assertTrue(_contains(json, '"trait_type":"Sparkle"'));
        assertTrue(_contains(json, '"animation_url":"data:image/svg+xml;base64,'));
        assertTrue(_contains(json, '"image":"data:image/svg+xml;base64,'));
        assertFalse(_contains(json, "Fundo"));
        assertFalse(_contains(json, "Roupa"));
        assertFalse(_contains(json, "Olhos"));

        string memory cjson = _jsonOf(art.contractURI());
        assertTrue(_contains(cjson, '"name":"Meowshell"'));
        assertTrue(_contains(cjson, "fully on-chain collection of 2,222 unique cute cat busts"));
        assertTrue(_contains(cjson, "https://meowshell.com"));
    }

    function testMintPublicAndPackedFromCatalog() public {
        _setPhase(Meowshell.Phase.Public);
        vm.prank(alice);
        art.mintPublic{value: 0.008 ether}(1);
        assertEq(art.totalSupply(), 1);
        assertEq(art.ownerOf(1), alice);
        uint32 packed = art.packedTraits(1);
        assertEq(packed, art.catalogAt(art.shuffleOf(1)));
        string memory svg = art.renderSVGOf(1);
        assertTrue(bytes(svg).length > 200);
        assertEq(art.renderSVG(packed, 0), svg);
    }

    function testMintedPacksAreUnique() public {
        _setPhase(Meowshell.Phase.Ended);
        uint256 n = 80;
        art.mintReserve(alice, n);
        assertEq(art.ownerOf(1), alice);
        assertEq(art.ownerOf(n), alice);
        assertEq(art.balanceOf(alice), n);
        for (uint256 id = 1; id <= n; ++id) {
            uint32 p = art.packedTraits(id);
            assertFalse(seenPack[p], "duplicate minted pack");
            seenPack[p] = true;
        }
        // transfer one token from the middle of the batch and confirm ownership walk
        vm.prank(alice);
        art.transferFrom(alice, bob, 40);
        assertEq(art.ownerOf(39), alice);
        assertEq(art.ownerOf(40), bob);
        assertEq(art.ownerOf(41), alice);
        assertEq(art.balanceOf(bob), 1);
        assertEq(art.balanceOf(alice), n - 1);
    }

    function testBatchMintPublic() public {
        _setPhase(Meowshell.Phase.Public);
        vm.prank(alice);
        art.mintPublic{value: 0.040 ether}(5);
        assertEq(art.totalSupply(), 5);
        assertEq(art.balanceOf(alice), 5);
        for (uint256 id = 1; id <= 5; ++id) {
            assertEq(art.ownerOf(id), alice);
        }
    }

    function testFreePhaseRequiresProofAndLimit() public {
        art.setMerkleRoots(_rootFor(alice), _rootFor(alice));
        _setPhase(Meowshell.Phase.Free);
        vm.prank(bob);
        vm.expectRevert(Meowshell.InvalidProof.selector);
        art.mintFree(emptyProof);

        vm.prank(alice);
        art.mintFree(emptyProof);
        assertEq(art.ownerOf(1), alice);
        assertEq(art.mintedFree(), 1);

        vm.prank(alice);
        vm.expectRevert(Meowshell.WalletLimit.selector);
        art.mintFree(emptyProof);
    }

    function testAllowlistPriceAndLimit() public {
        art.setMerkleRoots(bytes32(0), _rootFor(alice));
        _setPhase(Meowshell.Phase.Allowlist);
        vm.prank(alice);
        vm.expectRevert(Meowshell.WrongPrice.selector);
        art.mintAllowlist{value: 0.002 ether}(emptyProof, 1);

        vm.prank(alice);
        art.mintAllowlist{value: 0.006 ether}(emptyProof, 2);
        assertEq(art.totalSupply(), 2);
        assertEq(art.mintedAllowlist(), 2);
        assertEq(art.ownerOf(1), alice);
        assertEq(art.ownerOf(2), alice);

        vm.prank(alice);
        vm.expectRevert(Meowshell.WalletLimit.selector);
        art.mintAllowlist{value: 0.003 ether}(emptyProof, 1);
    }

    function testPublicWalletLimitAndPrice() public {
        _setPhase(Meowshell.Phase.Public);
        vm.prank(alice);
        art.mintPublic{value: 0.040 ether}(5);
        vm.prank(alice);
        vm.expectRevert(Meowshell.WalletLimit.selector);
        art.mintPublic{value: 0.008 ether}(1);

        vm.prank(bob);
        vm.expectRevert(Meowshell.WrongPrice.selector);
        art.mintPublic{value: 0.007 ether}(1);
    }

    function testReserveCapBeforeEndThenRollover() public {
        _setPhase(Meowshell.Phase.Public);
        art.mintReserve(alice, 111);
        vm.expectRevert(Meowshell.AllocExceeded.selector);
        art.mintReserve(alice, 1);
        _setPhase(Meowshell.Phase.Ended);
        art.mintReserve(bob, 5);
        assertEq(art.totalSupply(), 116);
        assertEq(art.ownerOf(112), bob);
        assertEq(art.ownerOf(116), bob);
    }

    function testRolloverFreeIntoAllowlist() public {
        art.setMerkleRoots(_rootFor(alice), _rootFor(bob));
        _setPhase(Meowshell.Phase.Free);
        vm.prank(alice);
        art.mintFree(emptyProof);
        _setPhase(Meowshell.Phase.Allowlist);
        assertEq(art.allowlistCap(), 1111 + 249);
        vm.prank(bob);
        art.mintAllowlist{value: 0.003 ether}(emptyProof, 1);
        assertEq(art.mintedAllowlist(), 1);
    }

    function testWrongPhase() public {
        _setPhase(Meowshell.Phase.Closed);
        vm.prank(alice);
        vm.expectRevert(Meowshell.WrongPhase.selector);
        art.mintPublic{value: 0.008 ether}(1);
    }

    function testWithdrawAndRoyalty() public {
        _setPhase(Meowshell.Phase.Public);
        vm.prank(alice);
        art.mintPublic{value: 0.008 ether}(1);
        uint256 before = address(this).balance;
        art.withdraw(address(this));
        assertEq(address(this).balance, before + 0.008 ether);

        (address rec, uint256 bps) = art.royaltyInfo(1, 10_000);
        assertEq(rec, address(this));
        assertEq(bps, 500);
    }

    function testInvalidTraitsRevert() public {
        uint32 bad = uint32(art.PACK_SPACE());
        vm.expectRevert(Meowshell.InvalidTraits.selector);
        art.renderSVG(bad, 0);
    }

    function testTokenURIMissingToken() public {
        vm.expectRevert(ERC721.TokenDoesNotExist.selector);
        art.tokenURI(1);
    }

    function testSupportsInterface() public view {
        assertTrue(art.supportsInterface(0x80ac58cd));
        assertTrue(art.supportsInterface(0x5b5e139f));
        assertTrue(art.supportsInterface(0x2a55205a));
        assertTrue(art.supportsInterface(0x01ffc9a7));
    }

    function testShuffleCommitRevealAndLockedMint() public {
        // already locked in setUp
        vm.expectRevert(Meowshell.ShuffleLocked.selector);
        art.commitShuffle(1);

        Meowshell fresh = new Meowshell();
        fresh.setArt(vm.readFileBinary("script/data/art.bin"));

        // mint works while the seed is unset (blind); only owner can reserve
        fresh.mintReserve(alice, 1);
        assertEq(fresh.totalSupply(), 1);
        (,, bool set_) = fresh.shuffleParams();
        assertFalse(set_);
        assertEq(fresh.shuffleRevealBlock(), 0);

        string memory hidden = fresh.tokenURI(1);
        assertTrue(_contains(hidden, "Unrevealed"));
        assertTrue(_contains(hidden, "Meowshell #1"));

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("Unauthorized()"));
        fresh.commitShuffle(2);

        vm.expectRevert(Meowshell.ShuffleNotReady.selector);
        fresh.lockShuffle();

        fresh.commitShuffle(2);
        uint64 target = fresh.shuffleRevealBlock();
        assertEq(target, uint64(block.number + 2));

        vm.expectRevert(Meowshell.ShuffleLocked.selector);
        fresh.commitShuffle(2);

        vm.expectRevert(Meowshell.ShuffleNotReady.selector);
        fresh.lockShuffle();
        vm.roll(target);
        vm.expectRevert(Meowshell.ShuffleNotReady.selector);
        fresh.lockShuffle();

        vm.roll(target + 1);
        // anyone may lock once the hash is available
        vm.prank(bob);
        fresh.lockShuffle();
        (,, set_) = fresh.shuffleParams();
        assertTrue(set_);

        string memory revealed = fresh.tokenURI(1);
        assertTrue(_contains(revealed, "Meowshell #1"));
        assertFalse(_contains(revealed, "Unrevealed"));
        assertTrue(_contains(revealed, "attributes"));

        vm.expectRevert(Meowshell.ShuffleLocked.selector);
        fresh.commitShuffle(1);
        vm.expectRevert(Meowshell.ShuffleLocked.selector);
        fresh.lockShuffle();
    }

    receive() external payable {}
}
