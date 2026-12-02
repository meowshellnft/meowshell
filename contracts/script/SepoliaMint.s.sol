// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {Meowshell} from "../src/Meowshell.sol";

/// @notice Phase helper for the Sepolia v3 demo. Step is selected by MINT_STEP:
///         free | allowlist | public | reserve | skip_to_allowlist | skip_to_public | skip_to_ended
///         CONTRACT must be set. For allowlist, PRIVATE_KEY is the WL wallet.
contract SepoliaMintScript is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        Meowshell art = Meowshell(vm.envAddress("CONTRACT"));
        string memory step = vm.envString("MINT_STEP");
        bytes32[] memory proof;
        if (vm.envExists("PROOF_0")) {
            proof = new bytes32[](1);
            proof[0] = vm.envBytes32("PROOF_0");
        }

        vm.startBroadcast(pk);
        if (keccak256(bytes(step)) == keccak256("free")) {
            art.mintFree(proof);
        } else if (keccak256(bytes(step)) == keccak256("allowlist")) {
            art.mintAllowlist{value: 0.003 ether}(proof, 1);
        } else if (keccak256(bytes(step)) == keccak256("public")) {
            art.mintPublic{value: 0.008 ether}(1);
        } else if (keccak256(bytes(step)) == keccak256("reserve")) {
            art.mintReserve(vm.addr(pk), 1);
        } else if (keccak256(bytes(step)) == keccak256("skip_to_allowlist")) {
            uint64 now_ = uint64(block.timestamp);
            art.setSchedule(now_ - 3, now_ - 2, now_ + 1 hours, now_ + 2 hours);
        } else if (keccak256(bytes(step)) == keccak256("skip_to_public")) {
            uint64 now_ = uint64(block.timestamp);
            art.setSchedule(now_ - 3, now_ - 2, now_ - 1, now_ + 1 hours);
        } else if (keccak256(bytes(step)) == keccak256("skip_to_ended")) {
            uint64 now_ = uint64(block.timestamp);
            art.setSchedule(now_ - 3, now_ - 2, now_ - 1, now_);
        } else {
            revert(step);
        }
        vm.stopBroadcast();
        console2.log("step", step);
        console2.log("phase", uint256(art.phase()));
        console2.log("totalSupply", art.totalSupply());
    }
}
