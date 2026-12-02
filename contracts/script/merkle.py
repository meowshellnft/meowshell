#!/usr/bin/env python3
"""Build Merkle roots and proofs for Meowshell free / allowlist CSVs.

Leaf: keccak256(abi.encodePacked(address))  — 20-byte address, no ABI padding.
Pairs: sorted (Solady MerkleProofLib / OpenZeppelin style).
Odd nodes at a level are promoted without hashing with zero.

CSV: one address per line, optional header row containing "address",
or a column named address. Duplicate and zero addresses are rejected.
The two lists must not overlap (a free-mint wallet should not also be
on the allowlist, per the launch rules).

Usage:
  python3 script/merkle.py --free script/data/free.csv --wl script/data/wl.csv \\
      --out script/data/merkle.json
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
from pathlib import Path

from eth_hash.auto import keccak


def _is_address(s: str) -> bool:
    s = s.strip()
    if s.startswith("0x") or s.startswith("0X"):
        s = s[2:]
    if len(s) != 40:
        return False
    try:
        int(s, 16)
    except ValueError:
        return False
    return True


def checksum(addr: str) -> str:
    raw = addr[2:] if addr.startswith(("0x", "0X")) else addr
    raw = raw.lower()
    hexed = keccak(raw.encode("ascii")).hex()
    out = "0x"
    for c, h in zip(raw, hexed):
        out += c.upper() if int(h, 16) >= 8 else c
    return out


def load_csv(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8-sig")
    lines = [ln.strip() for ln in text.splitlines() if ln.strip() and not ln.strip().startswith("#")]
    if not lines:
        raise SystemExit(f"{path}: empty")
    addrs: list[str] = []
    # Header + column?
    if "," in lines[0] or lines[0].lower().replace(" ", "") in {"address", "wallet", "addr"}:
        reader = csv.DictReader(text.splitlines())
        field = None
        for cand in ("address", "wallet", "addr", "account"):
            for name in reader.fieldnames or []:
                if name and name.strip().lower() == cand:
                    field = name
                    break
            if field:
                break
        if field is None and reader.fieldnames:
            # single column, even if oddly named, if values look like addresses
            field = reader.fieldnames[0]
        if field is None:
            raise SystemExit(f"{path}: no address column")
        rows = list(reader)
        for row in rows:
            val = (row.get(field) or "").strip()
            if not val or val.startswith("#"):
                continue
            if not _is_address(val):
                raise SystemExit(f"{path}: invalid address {val!r}")
            addrs.append(checksum(val))
    else:
        for ln in lines:
            if not _is_address(ln):
                raise SystemExit(f"{path}: invalid address {ln!r}")
            addrs.append(checksum(ln))

    seen: set[str] = set()
    ordered: list[str] = []
    for a in addrs:
        key = a.lower()
        if key == "0x" + "0" * 40:
            raise SystemExit(f"{path}: zero address is not allowed")
        if key in seen:
            raise SystemExit(f"{path}: duplicate {a}")
        seen.add(key)
        ordered.append(a)
    return ordered


def leaf(addr: str) -> bytes:
    raw = bytes.fromhex(addr[2:])
    assert len(raw) == 20
    return keccak(raw)


def hash_pair(a: bytes, b: bytes) -> bytes:
    if a > b:
        a, b = b, a
    return keccak(a + b)


def build(addresses: list[str]) -> tuple[str, dict[str, list[str]]]:
    if not addresses:
        raise SystemExit("cannot build an empty tree")
    nodes = [leaf(a) for a in addresses]
    proofs: list[list[bytes]] = [[] for _ in addresses]
    index_of = list(range(len(addresses)))
    while len(nodes) > 1:
        n = len(nodes)
        new_nodes: list[bytes] = []
        pos_to_new: dict[int, int] = {}
        for i in range(0, n, 2):
            if i + 1 < n:
                new_nodes.append(hash_pair(nodes[i], nodes[i + 1]))
            else:
                new_nodes.append(nodes[i])
            pos_to_new[i] = len(new_nodes) - 1
            if i + 1 < n:
                pos_to_new[i + 1] = len(new_nodes) - 1
        for leaf_i, pos in enumerate(index_of):
            sib = pos ^ 1
            if sib < n:
                proofs[leaf_i].append(nodes[sib])
            index_of[leaf_i] = pos_to_new[pos]
        nodes = new_nodes

    root = "0x" + nodes[0].hex()
    proof_map = {
        addresses[i]: ["0x" + h.hex() for h in proofs[i]] for i in range(len(addresses))
    }
    return root, proof_map


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--free", type=Path, required=True, help="CSV of free-mint wallets")
    ap.add_argument("--wl", type=Path, required=True, help="CSV of allowlist wallets")
    ap.add_argument("--out", type=Path, required=True, help="JSON output path")
    args = ap.parse_args()

    free = load_csv(args.free)
    wl = load_csv(args.wl)

    overlap = set(a.lower() for a in free) & set(a.lower() for a in wl)
    if overlap:
        sample = ", ".join(sorted(overlap)[:5])
        raise SystemExit(f"free and allowlist overlap ({len(overlap)} wallets), e.g. {sample}")

    free_root, free_proofs = build(free)
    wl_root, wl_proofs = build(wl)

    payload = {
        "leaf": "keccak256(abi.encodePacked(address))",
        "pairing": "sorted pairs (Solady MerkleProofLib)",
        "odd_leaf": "promoted (not hashed with zero)",
        "free": {
            "root": free_root,
            "count": len(free),
            "addresses": free,
            "proofs": free_proofs,
        },
        "allowlist": {
            "root": wl_root,
            "count": len(wl),
            "addresses": wl,
            "proofs": wl_proofs,
        },
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(payload, indent=2) + "\n")
    print(f"free root       {free_root}  ({len(free)} wallets)")
    print(f"allowlist root  {wl_root}  ({len(wl)} wallets)")
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
