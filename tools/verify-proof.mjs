// Usage:
//   node verify-proof.mjs <address> <root> <proofJson>
//   node verify-proof.mjs --rebuild <addresses.txt>     (one address per line)
import { readFileSync } from "node:fs";
import { encodePacked, getAddress, keccak256 } from "viem";

const leafOf = (a) => keccak256(encodePacked(["address"], [getAddress(a)]));
const pair = (a, b) => {
  const [lo, hi] = a.toLowerCase() < b.toLowerCase() ? [a, b] : [b, a];
  return keccak256(encodePacked(["bytes32", "bytes32"], [lo, hi]));
};

if (process.argv[2] === "--rebuild") {
  const addrs = readFileSync(process.argv[3], "utf8").split(/\r?\n/).map((s) => s.trim()).filter(Boolean);
  const uniq = [...new Map(addrs.map((a) => [getAddress(a).toLowerCase(), leafOf(a)])).values()];
  let level = uniq.sort();                     // leaves sorted ascending by hash
  while (level.length > 1) {
    const next = [];
    for (let i = 0; i < level.length; i += 2) next.push(pair(level[i], level[i + 1] ?? level[i])); // odd node pairs with itself
    level = next;
  }
  console.log("root", level[0]);
} else {
  const [address, root, proofJson] = process.argv.slice(2);
  let h = leafOf(address);
  for (const s of JSON.parse(proofJson)) h = pair(h, s);
  console.log(h.toLowerCase() === root.toLowerCase() ? "VALID: proof matches root" : "INVALID");
}
