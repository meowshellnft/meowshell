// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;
import {Test, console2} from "forge-std/Test.sol";
import {Meowshell} from "../src/Meowshell.sol";

contract MeasureV5 is Test {
    function testGasReport() public {
        bytes memory blob = vm.readFileBinary("script/data/art.bin");
        uint256 g;
        g = gasleft();
        Meowshell nft = new Meowshell();
        uint256 deployGas = g - gasleft();

        g = gasleft();
        nft.setArt(blob);
        uint256 setArtGas = g - gasleft();

        nft.commitShuffle(1);
        vm.roll(block.number + 2);
        nft.lockShuffle();
        uint64 t = uint64(block.timestamp);
        nft.setSchedule(t, t, t, t + 1 days);

        address a1 = address(0xA1);
        address a2 = address(0xA2);
        address a5 = address(0xA5);
        vm.deal(a1, 1 ether);
        vm.deal(a2, 1 ether);
        vm.deal(a5, 1 ether);

        g = gasleft();
        vm.prank(a1);
        nft.mintPublic{value: 0.008 ether}(1);
        uint256 mint1 = g - gasleft();

        g = gasleft();
        vm.prank(a2);
        nft.mintPublic{value: 0.016 ether}(2);
        uint256 mint2 = g - gasleft();

        g = gasleft();
        vm.prank(a5);
        nft.mintPublic{value: 0.040 ether}(5);
        uint256 mint5 = g - gasleft();

        // subsequent mint of 1 from a fresh wallet after contract is warm
        address a1b = address(0xB1);
        vm.deal(a1b, 1 ether);
        g = gasleft();
        vm.prank(a1b);
        nft.mintPublic{value: 0.008 ether}(1);
        uint256 mint1b = g - gasleft();

        g = gasleft();
        string memory svg = nft.renderSVGOf(1);
        uint256 svgGas = g - gasleft();
        g = gasleft();
        string memory uri = nft.tokenURI(1);
        uint256 uriGas = g - gasleft();

        console2.log("deploy gasleft", deployGas);
        console2.log("setArt gasleft", setArtGas);
        console2.log("mint1 first", mint1);
        console2.log("mint2", mint2);
        console2.log("mint5", mint5);
        console2.log("mint1 subsequent", mint1b);
        console2.log("renderSVG", svgGas, "bytes", bytes(svg).length);
        console2.log("tokenURI", uriGas, "bytes", bytes(uri).length);
        console2.log("supply", nft.totalSupply());
    }
}
