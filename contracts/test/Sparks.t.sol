// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {Meowshell} from "../src/Meowshell.sol";
import {ERC721} from "solady/tokens/ERC721.sol";
import {Base64} from "solady/utils/Base64.sol";

contract SparksTest is Test {
    Meowshell internal art;
    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal treasury = address(0x7EA5);
    uint256 internal constant FEE = 0.0006 ether;

    function setUp() public {
        art = new Meowshell();
        art.setArt(vm.readFileBinary("script/data/art.bin"));
        art.commitShuffle(1);
        vm.roll(block.number + 2);
        art.lockShuffle();
        uint64 t = uint64(block.timestamp);
        art.setSchedule(t, t, t, t);
        art.mintReserve(alice, 40);
        art.mintReserve(bob, 2);
        vm.deal(alice, 1 ether);
        vm.deal(bob, 1 ether);
    }

    function _ids(uint256 from, uint256 n) internal pure returns (uint256[] memory a) {
        a = new uint256[](n);
        for (uint256 i; i < n; ++i) a[i] = from + i;
    }

    function _has(string memory hay, string memory needle) internal pure returns (bool) {
        bytes memory h = bytes(hay);
        bytes memory n = bytes(needle);
        if (n.length > h.length) return false;
        for (uint256 i; i <= h.length - n.length; ++i) {
            bool ok = true;
            for (uint256 j; j < n.length; ++j) {
                if (h[i + j] != n[j]) { ok = false; break; }
            }
            if (ok) return true;
        }
        return false;
    }

    function testLevelThresholds() public {
        assertEq(art.levelOf(1), 0);
        uint256[7] memory want = [uint256(0), 1, 2, 2, 3, 3, 3];
        vm.startPrank(alice);
        for (uint256 i = 1; i <= 6; ++i) {
            art.burnForSparks{value: FEE}(_ids(1 + i, 1), 1);
            assertEq(art.sparks(1), i);
            assertEq(art.levelOf(1), want[i]);
        }
        art.burnForSparks{value: FEE}(_ids(8, 26), 1); // 32 sparks
        vm.stopPrank();
        assertEq(art.sparks(1), 32);
        assertEq(art.levelOf(1), 6);
        assertEq(art.totalSupply(), 42 - 32);
    }

    function testSparksCarryOver() public {
        vm.startPrank(alice);
        art.burnForSparks{value: FEE}(_ids(2, 3), 1); // #1 has 3
        art.burnForSparks{value: FEE}(_ids(1, 1), 10); // #10 gets 1 + 3
        vm.stopPrank();
        assertEq(art.sparks(1), 0);
        assertEq(art.sparks(10), 4);
        assertEq(art.levelOf(10), 3);
        vm.expectRevert(ERC721.TokenDoesNotExist.selector);
        art.ownerOf(1);
        assertEq(art.burnedCount(), 4);
    }

    function testBurnReverts() public {
        vm.prank(alice);
        vm.expectRevert(Meowshell.NotTokenOwner.selector);
        art.burnForSparks{value: FEE}(_ids(2, 1), 41); // target is bob's

        vm.prank(alice);
        vm.expectRevert(Meowshell.NotTokenOwner.selector);
        art.burnForSparks{value: FEE}(_ids(41, 1), 1); // burning bob's

        vm.prank(alice);
        vm.expectRevert(Meowshell.SelfBurn.selector);
        art.burnForSparks{value: FEE}(_ids(1, 1), 1);
    }

    function testLevelRecolorsAndMetadata() public {
        uint32 packed = art.packedTraits(1);
        string memory l0 = art.renderSVG(packed, 0);
        assertEq(art.renderSVGOf(1), l0);
        assertTrue(_has(l0, "#33ff66"));
        assertFalse(_has(l0, "#4da6ff"));

        vm.prank(alice);
        art.burnForSparks{value: FEE}(_ids(2, 1), 1);
        string memory l1 = art.renderSVGOf(1);
        assertEq(l1, art.renderSVG(packed, 1));
        assertTrue(_has(l1, "#4da6ff"), "body blue at L1");
        assertFalse(_has(l1, "#33ff66") && !_has(l0, "#33ff66"));

        string memory uri = art.tokenURI(1);
        assertTrue(_has(uri, '{"trait_type":"Level","value":1}'));
        assertTrue(_has(uri, "data:image/svg+xml;base64,"));
    }

    function testAllLevelsRenderForManyCats() public view {
        for (uint256 i; i < 12; ++i) {
            uint32 packed = art.catalogAt(i * 181);
            for (uint256 l; l <= 6; ++l) {
                assertGt(bytes(art.renderSVG(packed, l)).length, 200);
            }
        }
    }

    function testRuntimeSizeUnderLimit() public view {
        assertLe(address(art).code.length, 24576);
    }

    function testMintAfterBurnUsesFreshIds() public {
        vm.prank(alice);
        art.burnForSparks{value: FEE}(_ids(2, 4), 1);
        assertEq(art.totalSupply(), 38);
        assertEq(art.burnedCount(), 4);
        art.mintReserve(bob, 1);
        assertEq(art.ownerOf(43), bob);
        assertEq(art.totalSupply(), 39);
        vm.expectRevert();
        art.ownerOf(2);
        assertEq(art.sparks(1), 4);
        assertEq(art.levelOf(1), 3);
    }

    function testBurnFeeDefaultAndExactValue() public {
        assertEq(art.burnFee(), FEE);
        vm.startPrank(alice);
        vm.expectRevert(Meowshell.WrongPrice.selector);
        art.burnForSparks(_ids(2, 1), 1);
        vm.expectRevert(Meowshell.WrongPrice.selector);
        art.burnForSparks{value: FEE - 1}(_ids(2, 1), 1);
        vm.expectRevert(Meowshell.WrongPrice.selector);
        art.burnForSparks{value: FEE * 3}(_ids(2, 3), 1); // not per cat
        vm.expectRevert(Meowshell.InvalidQty.selector);
        art.burnForSparks{value: FEE}(new uint256[](0), 1);
        art.burnForSparks{value: FEE}(_ids(2, 3), 1); // one fee for three cats
        vm.stopPrank();
        assertEq(address(art).balance, FEE);
        assertEq(art.sparks(1), 3);
    }

    function testSetBurnFeeOnlyOwnerAndZero() public {
        vm.prank(alice);
        vm.expectRevert();
        art.setBurnFee(1);

        art.setBurnFee(0.001 ether);
        assertEq(art.burnFee(), 0.001 ether);
        vm.prank(alice);
        art.burnForSparks{value: 0.001 ether}(_ids(2, 1), 1);

        art.setBurnFee(0);
        vm.prank(alice);
        art.burnForSparks(_ids(3, 1), 1);
        assertEq(art.sparks(1), 2);
    }

    function testBurnFeesWithdrawToTreasury() public {
        vm.prank(alice);
        art.burnForSparks{value: FEE}(_ids(2, 1), 1);
        vm.prank(bob);
        art.burnForSparks{value: FEE}(_ids(42, 1), 41);
        assertEq(address(art).balance, 2 * FEE);

        vm.prank(alice);
        vm.expectRevert();
        art.withdraw(alice);

        art.withdraw(treasury);
        assertEq(treasury.balance, 2 * FEE);
        assertEq(address(art).balance, 0);
    }
}
