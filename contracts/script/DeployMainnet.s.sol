// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {Meowshell} from "../src/Meowshell.sol";

/// @notice Mainnet launch script. It does not read, hold, or import any private key.
///
/// The signer comes only from the Foundry CLI, for example:
///   forge script script/DeployMainnet.s.sol --rpc-url $MAINNET_RPC \\
///     --broadcast --ledger --sender <LEDGER_ADDRESS> --slow
///
/// Transaction order (exactly two txs, both from the Ledger owner):
///   1. constructor() — no arguments — contract is locked at birth
///   2. setArt(bytes) with script/data/art.bin
///
/// Do NOT pass --private-key. Do NOT set a schedule, Merkle roots, or shuffle
/// in this script. After the mint ends, call commitShuffle then lockShuffle
/// in later txs (see MAINNET-DEPLOY-PT.md).
///
/// Rehearsal: only broadcast this against a local Anvil *fork* of mainnet,
/// never against a live mainnet RPC unless you intend to publish.
contract DeployMainnetScript is Script {
    function run() external {
        bytes memory art = vm.readFileBinary("script/data/art.bin");
        require(art.length == 16261, "unexpected art.bin size");

        address deployer = msg.sender;
        if (deployer == address(0)) deployer = tx.origin;

        vm.startBroadcast();
        Meowshell nft = new Meowshell();
        nft.setArt(art);
        vm.stopBroadcast();

        console2.log("Meowshell", address(nft));
        console2.log("owner", nft.owner());
        console2.log("art pointer", nft.artPointer());
        console2.log("phase (0=Closed)", uint256(nft.phase()));
        (uint16 mul, uint16 off, bool shuffleSet) = nft.shuffleParams();
        console2.log("shuffle set", shuffleSet);
        console2.log("shuffle mul/off", mul, off);
        console2.log("reveal block", nft.shuffleRevealBlock());
        (address royaltyTo, uint256 royaltyBps) = nft.royaltyInfo(1, 10_000);
        console2.log("royalty receiver", royaltyTo);
        console2.log("royalty bps on 10000", royaltyBps);
        console2.log("deployer / signer", deployer);
    }
}
