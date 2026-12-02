# Meowshell contract

Meowshell is one Solidity contract: an ERC-721 of 2,222 unique 40×40 pixel cats, with ERC-2981 royalties, on-chain SVG metadata, and burn-to-evolve levels. The art is a single SSTORE2 blob. There is no proxy.

## Sepolia (testnet)

| | Address |
|---|---|
| Meowshell v8 | [`0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5`](https://sepolia.etherscan.io/address/0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5) |
| Art (SSTORE2) | `0x4f681ff6a762D4607460a22b2FCA8df55cffBd79` |

Sourcify reports a [full match](https://repo.sourcify.dev/11155111/0xFA24a9786B8eb966EED6eAf85e88016BfE1952B5) for the v8 contract.

This deployment is testnet only. Sepolia tokens have no value. The contract has **no audit** and there is **no mainnet deployment**.

## Run the tests

```bash
git clone --recurse-submodules https://github.com/meowshellnft/meowshell.git
cd meowshell/contracts
forge test --gas-limit 500000000
```

`foundry.toml` pins solc 0.8.28 with `via_ir = true` and `optimizer_runs = 80`. Dependencies are git submodules: Solady v0.1.27 and forge-std v1.17.0.
