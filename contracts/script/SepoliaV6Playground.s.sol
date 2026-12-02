// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {Meowshell} from "../src/Meowshell.sol";

/// @notice Testnet-only helpers. STEP = mint_and_commit | lock | mint_public | burn
///         burn: BURN_IDS (comma list) into BURN_TARGET.
contract SepoliaV6Playground is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        Meowshell nft = Meowshell(vm.envAddress("CONTRACT"));
        string memory step = vm.envString("STEP");
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);
        if (keccak256(bytes(step)) == keccak256("mint_and_commit")) {
            nft.mintReserve(deployer, 5);
            nft.commitShuffle(3);
        } else if (keccak256(bytes(step)) == keccak256("lock")) {
            nft.lockShuffle();
        } else if (keccak256(bytes(step)) == keccak256("mint_public")) {
            nft.mintPublic{value: 0.008 ether}(1);
        } else if (keccak256(bytes(step)) == keccak256("burn")) {
            nft.burnForSparks{value: nft.burnFee()}(vm.envUint("BURN_IDS", ","), vm.envUint("BURN_TARGET"));
        } else {
            revert(step);
        }
        vm.stopBroadcast();

        console2.log("step", step);
        console2.log("phase", uint256(nft.phase()));
        console2.log("totalSupply", nft.totalSupply());
        console2.log("reveal block", nft.shuffleRevealBlock());
        (uint16 mul, uint16 off, bool set_) = nft.shuffleParams();
        console2.log("shuffle set", set_);
        console2.log("shuffle mul/off", mul, off);
    }
}
