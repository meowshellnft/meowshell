// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {Meowshell} from "../src/Meowshell.sol";

/// @notice Sepolia / test deploy. Requires PRIVATE_KEY (never use on mainnet).
///         Env: FREE_ROOT / ALLOWLIST_ROOT and SCHEDULE_* optional.
///         Do not commit or lock the shuffle here — on mainnet the owner
///         commits a future block hash after the mint ends. See DeployMainnet.s.sol.
contract DeployScript is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        bytes memory art = vm.readFileBinary("script/data/art.bin");

        vm.startBroadcast(pk);
        Meowshell nft = new Meowshell();
        console2.log("Meowshell deployed at", address(nft));
        nft.setArt(art);
        console2.log("art uploaded, pointer", nft.artPointer());


        try vm.envBytes32("FREE_ROOT") returns (bytes32 freeRoot) {
            bytes32 wlRoot = vm.envBytes32("ALLOWLIST_ROOT");
            nft.setMerkleRoots(freeRoot, wlRoot);
            console2.log("merkle roots set");
        } catch {}

        try vm.envUint("SCHEDULE_START") returns (uint256 start) {
            nft.setSchedule(
                uint64(start),
                uint64(vm.envUint("SCHEDULE_FREE_END")),
                uint64(vm.envUint("SCHEDULE_ALLOWLIST_END")),
                uint64(vm.envUint("SCHEDULE_PUBLIC_END"))
            );
            console2.log("schedule set, start", start);
        } catch {}

        vm.stopBroadcast();
    }
}

contract MeasureGasScript is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        bytes memory art = vm.readFileBinary("script/data/art.bin");
        bytes32 leaf = keccak256(abi.encodePacked(deployer));
        bytes32[] memory proof;

        vm.startBroadcast(pk);
        Meowshell nft = new Meowshell();
        nft.setArt(art);
        nft.commitShuffle(1);
        vm.roll(block.number + 2);
        nft.lockShuffle();
        nft.setMerkleRoots(leaf, leaf);
        uint64 t = uint64(block.timestamp);
        nft.setSchedule(t, t + 1 hours, t + 2 hours, t + 3 hours);
        nft.mintFree(proof);
        nft.setSchedule(t, t, t + 2 hours, t + 3 hours);
        nft.mintAllowlist{value: 0.006 ether}(proof, 2);
        nft.setSchedule(t, t, t, t + 3 hours);
        nft.mintPublic{value: 0.040 ether}(5);
        nft.setSchedule(t, t, t, t);
        nft.mintReserve(deployer, 1);
        vm.stopBroadcast();

        console2.log("address", address(nft));
        console2.log("totalSupply", nft.totalSupply());
    }
}
