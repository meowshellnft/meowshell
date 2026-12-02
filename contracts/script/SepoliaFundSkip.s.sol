// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {Meowshell} from "../src/Meowshell.sol";

contract SepoliaFundSkip is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        Meowshell art = Meowshell(vm.envAddress("CONTRACT"));
        address minter2 = vm.envAddress("MINTER2");
        vm.startBroadcast(pk);
        (bool ok,) = minter2.call{value: 0.01 ether}("");
        require(ok, "fund");
        uint64 now_ = uint64(block.timestamp);
        art.setSchedule(now_ - 3, now_ - 2, now_ + 1 hours, now_ + 2 hours);
        vm.stopBroadcast();
        console2.log("funded", minter2);
        console2.log("phase", uint256(art.phase()));
    }
}
