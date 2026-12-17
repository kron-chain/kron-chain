#!/usr/bin/env python3
"""Render KRON genesis.json with sorted Luban validators, 100M KRON treasury, and standard predeploys."""

import argparse
import json
from pathlib import Path

ONE_HUNDRED_MILLION_KRON_HEX = hex(100_000_000 * 10**18)
ONE_KRON_WEI_DEC = str(10**18)


def strip_0x(value: str) -> str:
    return value[2:] if value.startswith(("0x", "0X")) else value


def normalize_hex_bytes(value: str, expected_bytes: int, label: str) -> bytes:
    raw = bytes.fromhex(strip_0x(value).strip())
    if len(raw) != expected_bytes:
        raise ValueError(f"{label} must be {expected_bytes} bytes, got {len(raw)}")
    return raw


def build_luban_extra_data(validators: list[dict]) -> str:
    # Parlia requires validators sorted strictly ascending by 20-byte address.
    parsed = []
    for item in validators:
        addr = normalize_hex_bytes(item["address"], 20, "validator address")
        bls = normalize_hex_bytes(item["bls_pubkey"], 48, "BLS public key")
        parsed.append((addr, bls))
    parsed.sort(key=lambda pair: pair[0])

    if not (1 <= len(parsed) <= 255):
        raise ValueError("validator count must be between 1 and 255")

    vanity = bytes(32)
    count = bytes([len(parsed)])
    body = b"".join(addr + bls for addr, bls in parsed)
    seal = bytes(65)
    return "0x" + (vanity + count + body + seal).hex()


def build_genesis(
    chain_id: int,
    period: int,
    epoch: int,
    treasury: str,
    validators: list[dict],
    predeploys: dict,
    timestamp: int,
) -> dict:
    treasury_addr = "0x" + normalize_hex_bytes(treasury, 20, "treasury address").hex()
    alloc = {
        treasury_addr: {
            "balance": ONE_HUNDRED_MILLION_KRON_HEX,
        }
    }
    for addr, meta in predeploys.items():
        norm_addr = "0x" + normalize_hex_bytes(addr, 20, f"predeploy {addr}").hex()
        alloc[norm_addr] = {
            "balance": "0x0",
            "nonce": "0x1",
            "code": meta["code"],
        }

    return {
        "config": {
            "chainId": chain_id,
            "homesteadBlock": 0,
            "eip150Block": 0,
            "eip155Block": 0,
            "eip158Block": 0,
            "byzantiumBlock": 0,
            "constantinopleBlock": 0,
            "petersburgBlock": 0,
            "istanbulBlock": 0,
            "muirGlacierBlock": 0,
            "berlinBlock": 0,
            "londonBlock": 0,
            "ramanujanBlock": 0,
            "nielsBlock": 0,
            "mirrorSyncBlock": 0,
            "brunoBlock": 0,
            "eulerBlock": 0,
            "nanoBlock": 0,
            "moranBlock": 0,
            "gibbsBlock": 0,
            "planckBlock": 0,
            "lubanBlock": 0,
            "platoBlock": 0,
            "hertzBlock": 0,
            "hertzfixBlock": 0,
            "shanghaiTime": 0,
            "keplerTime": 0,
            "feynmanTime": 0,
            "feynmanFixTime": 0,
            "cancunTime": 0,
            "blobSchedule": {
                "cancun": {
                    "target": 3,
                    "max": 6,
                    "baseFeeUpdateFraction": 3338477,
                }
            },
            "parlia": {
                "period": period,
                "epoch": epoch,
                "purePoA": True,
                "blockReward": ONE_KRON_WEI_DEC,
            },
        },
        "nonce": "0x0",
        "timestamp": hex(timestamp),
        "extraData": build_luban_extra_data(validators),
        "gasLimit": "0x1c9c380",
        "difficulty": "0x1",
        "mixHash": "0x" + "00" * 32,
        "coinbase": "0x" + "00" * 20,
        "alloc": alloc,
        "number": "0x0",
        "gasUsed": "0x0",
        "parentHash": "0x" + "00" * 32,
        "baseFeePerGas": "0x0",
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Render KRON genesis.json")
    parser.add_argument("--chain-id", type=int, default=89601)
    parser.add_argument("--period", type=int, default=1)
    parser.add_argument("--epoch", type=int, default=30)
    parser.add_argument("--timestamp", type=int, default=0)
    parser.add_argument("--treasury", required=True)
    parser.add_argument("--validators-file", required=True, type=Path)
    parser.add_argument(
        "--predeploys-file",
        default=Path(__file__).resolve().parent / "predeploy_bytecodes.json",
        type=Path,
    )
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    validators = json.loads(args.validators_file.read_text())
    predeploys = json.loads(args.predeploys_file.read_text())
    genesis = build_genesis(
        chain_id=args.chain_id,
        period=args.period,
        epoch=args.epoch,
        treasury=args.treasury,
        validators=validators,
        predeploys=predeploys,
        timestamp=args.timestamp,
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(genesis, indent=2) + "\n")
    print(f"Wrote {args.output} (chainId={args.chain_id}, validators={len(validators)})")


if __name__ == "__main__":
    main()
