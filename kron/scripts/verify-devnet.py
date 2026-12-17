#!/usr/bin/env python3
"""End-to-end automated acceptance suite for KRON 4-node pure-chain local devnet."""

import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

KRON_DIR = Path(__file__).resolve().parent.parent
PUBLIC_RPC_URL = "http://127.0.0.1:8545"
INTERNAL_ARCHIVE_URL = "http://127.0.0.1:18545"
EXPECTED_CHAIN_ID = 89601
ONE_KRON = 10**18
PREMINE_KRON = 100_000_000 * ONE_KRON

CREATE2_FACTORY = "0x4e59b44847b379578588920cA78FbF26c0B4956C"
SAFE_FACTORY = "0x914d7Fec6aaC8cd542e72Bca78B30650d45643d7"
MULTICALL3 = "0xcA11bde05977b3631167028862bE2a173976CA11"
FACTORY_RUNTIME = (
    "0x7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe"
    "03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3"
)


def rpc(method: str, params=None, url: str = PUBLIC_RPC_URL):
    payload = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params or []}).encode()
    req = urllib.request.Request(url, data=payload, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=10) as resp:
        data = json.loads(resp.read().decode())
    if "error" in data:
        raise RuntimeError(f"RPC {method} error: {data['error']}")
    return data["result"]


def raw_post(payload_obj, url: str = PUBLIC_RPC_URL) -> tuple[int, str]:
    req = urllib.request.Request(
        url,
        data=json.dumps(payload_obj).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def load_env() -> dict[str, str]:
    env = {}
    for line in (KRON_DIR / "secrets/devnet/devnet.env").read_text().splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip()
    return env


def run_cmd(args: list[str]) -> str:
    return subprocess.check_output(args, text=True).strip()


def wait_for_block(target: int, timeout: int = 90) -> int:
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            cur = int(rpc("eth_blockNumber"), 16)
            if cur >= target:
                return cur
        except Exception:
            pass
        time.sleep(1)
    raise AssertionError(f"Timed out waiting for block {target}")


def check_1_chain_and_interval() -> None:
    chain_id = int(rpc("eth_chainId"), 16)
    assert chain_id == EXPECTED_CHAIN_ID, f"chainId={chain_id}, want {EXPECTED_CHAIN_ID}"
    latest = wait_for_block(12, timeout=45)
    start = max(5, latest - 5)
    miners = set()
    blocks = [rpc("eth_getBlockByNumber", [hex(n), False]) for n in range(start, start + 6)]
    deltas = []
    for i in range(1, len(blocks)):
        deltas.append(int(blocks[i]["timestamp"], 16) - int(blocks[i - 1]["timestamp"], 16))
        miners.add(blocks[i]["miner"].lower())
    miners.add(blocks[0]["miner"].lower())
    assert all(d == 1 for d in deltas), f"Expected 1s block deltas, got {deltas}"
    assert len(miners) == 3, f"Expected all 3 validators rotating, got {miners}"
    print(f"[PASS] 1. chainId={chain_id}, 1s block deltas={deltas} (blocks {start}..{start+5}), 3 validators rotating")


def check_2_premine_and_supply(treasury: str, vals: list[str]) -> None:
    bal0 = int(rpc("eth_getBalance", [treasury, "0x0"]), 16)
    assert bal0 == PREMINE_KRON, f"Genesis treasury balance={bal0}, want {PREMINE_KRON}"
    for v in vals:
        vb0 = int(rpc("eth_getBalance", [v, "0x0"]), 16)
        assert vb0 == 0, f"Genesis validator {v} balance={vb0}, want 0"

    h = 6
    total = int(rpc("eth_getBalance", [treasury, hex(h)]), 16)
    for v in vals:
        total += int(rpc("eth_getBalance", [v, hex(h)]), 16)
    want_total = PREMINE_KRON + h * ONE_KRON
    assert total == want_total, f"Supply at block {h} = {total}, want {want_total}"
    print(f"[PASS] 2. Genesis premine = 100,000,000 KRON exact; supply at block {h} = 100,000,006 KRON")


def check_3_and_4_rewards_and_predeploys(vals: list[str]) -> str:
    blk = rpc("eth_getBlockByNumber", ["0x5", False])
    assert len(blk["transactions"]) == 0, "Expected block 5 to be empty"
    miner = blk["miner"]
    b_prev = int(rpc("eth_getBalance", [miner, "0x4"]), 16)
    b_cur = int(rpc("eth_getBalance", [miner, "0x5"]), 16)
    assert b_cur - b_prev == ONE_KRON, f"Empty block reward={b_cur - b_prev}, want {ONE_KRON}"

    mc_code = rpc("eth_getCode", [MULTICALL3, "latest"])
    assert len(mc_code) > 1000, "Multicall3 bytecode missing"
    mc_res = int(rpc("eth_call", [{"to": MULTICALL3, "data": "0x42cbb15c"}, "latest"]), 16)
    assert mc_res > 0, f"Multicall3.getBlockNumber() returned {mc_res}"

    sf_code = rpc("eth_getCode", [SAFE_FACTORY, "latest"])
    assert sf_code.lower() == FACTORY_RUNTIME, "Safe Singleton Factory runtime bytecode mismatch"
    initcode = "600a600c600039600a6000f3602a60005260206000f3"
    salt = f"{int(time.time()):064x}"
    calldata = "0x" + salt + initcode
    sim_safe = rpc("eth_call", [{"to": SAFE_FACTORY, "data": calldata}, "latest"])
    assert len(sim_safe) == 42, f"Safe factory CREATE2 call returned unexpected addr {sim_safe}"

    # Verify public RPC gas price matches validator floor (>= 1 Gwei) so standard wallets get mined.
    gas_price = int(rpc("eth_gasPrice"), 16)
    prio_fee = int(rpc("eth_maxPriorityFeePerGas"), 16)
    assert gas_price >= 1_000_000_000, f"Public eth_gasPrice too low: {gas_price}"
    assert prio_fee >= 1_000_000_000, f"Public eth_maxPriorityFeePerGas too low: {prio_fee}"

    # Sign CREATE2 tx using the EXACT gasPrice quoted by public RPC, then broadcast via public gateway.
    c2_code = rpc("eth_getCode", [CREATE2_FACTORY, "latest"])
    assert c2_code.lower() == FACTORY_RUNTIME, "Nick's Create2 Factory runtime bytecode mismatch"
    sender = vals[0]
    nonce_hex = rpc("eth_getTransactionCount", [sender, "pending"])
    js = (
        f"eth.signTransaction({{from:'{sender}',to:'{CREATE2_FACTORY}',nonce:'{nonce_hex}',"
        f"data:'{calldata}',gas:'0x30d40',maxPriorityFeePerGas:'{hex(prio_fee)}',maxFeePerGas:'{hex(gas_price)}'}}).raw"
    )
    raw_tx = run_cmd(["docker", "exec", "kron-validator-1", "geth", "attach", "--exec", js, "/data/geth.ipc"]).strip('"')
    assert raw_tx.startswith("0x") and len(raw_tx) > 100, f"Bad raw tx: {raw_tx}"
    tx_hash = rpc("eth_sendRawTransaction", [raw_tx])
    assert tx_hash.startswith("0x") and len(tx_hash) == 66, f"Bad tx hash: {tx_hash}"

    receipt = None
    for _ in range(20):
        receipt = rpc("eth_getTransactionReceipt", [tx_hash])
        if receipt is not None:
            break
        time.sleep(0.5)
    assert receipt is not None and int(receipt["status"], 16) == 1, f"Create2 tx failed: {receipt}"

    tx_blk_num = int(receipt["blockNumber"], 16)
    tx_blk = rpc("eth_getBlockByNumber", [hex(tx_blk_num), False])
    tx_miner = tx_blk["miner"]
    gas_used = int(receipt["gasUsed"], 16)
    eff_price = int(receipt["effectiveGasPrice"], 16)
    base_fee = int(tx_blk.get("baseFeePerGas", "0x0"), 16)
    tip_paid = gas_used * (eff_price - base_fee)

    m_prev = int(rpc("eth_getBalance", [tx_miner, hex(tx_blk_num - 1)]), 16)
    m_cur = int(rpc("eth_getBalance", [tx_miner, hex(tx_blk_num)]), 16)
    expected_delta = ONE_KRON + tip_paid
    if tx_miner.lower() == sender.lower():
        expected_delta -= gas_used * eff_price
    assert m_cur - m_prev == expected_delta, (
        f"Non-empty block {tx_blk_num} miner delta={m_cur - m_prev}, want {expected_delta}"
    )

    deployed_addr = rpc("eth_call", [{"to": CREATE2_FACTORY, "data": calldata}, hex(tx_blk_num - 1)])
    deployed_code = rpc("eth_getCode", [deployed_addr, "latest"])
    assert deployed_code == "0x602a60005260206000f3", f"Unexpected deployed code {deployed_code}"
    val42 = int(rpc("eth_call", [{"to": deployed_addr, "data": "0x"}, "latest"]), 16)
    assert val42 == 42, f"Deployed CREATE2 contract returned {val42}, want 42"

    print(
        f"[PASS] 3&4. Empty block=+1 KRON; Non-empty block #{tx_blk_num} (+1 KRON + {tip_paid} wei tip); "
        f"Multicall3/SafeFactory/Create2Factory verified (tx={tx_hash[:12]}...)"
    )
    return tx_hash


def check_5_epoch_and_finality() -> None:
    print("       Waiting for chain to cross epoch 30 (to block >= 35)...")
    wait_for_block(35, timeout=60)
    fin1_num = 0
    for _ in range(30):
        fin1 = rpc("eth_getBlockByNumber", ["finalized", False])
        fin1_num = int(fin1["number"], 16) if fin1 else 0
        if fin1_num > 30:
            break
        time.sleep(1)
    assert fin1_num > 30, f"finalized ({fin1_num}) did not cross epoch 30 within 30s"
    time.sleep(4)
    fin2 = rpc("eth_getBlockByNumber", ["finalized", False])
    fin2_num = int(fin2["number"], 16)
    latest = int(rpc("eth_blockNumber"), 16)
    assert fin2_num > fin1_num, f"finalized not advancing: {fin1_num} -> {fin2_num}"
    assert latest - fin2_num <= 6, f"finalized lagging too far: latest={latest}, finalized={fin2_num}"
    print(f"[PASS] 5. Crossed epoch=30 cleanly (latest={latest}, finalized={fin1_num}->{fin2_num})")


def check_6_security_isolation() -> None:
    for v in ("kron-validator-1", "kron-validator-2", "kron-validator-3"):
        ports = run_cmd(["docker", "port", v])
        assert ports == "", f"Validator {v} exposed ports: {ports}"

    for bad_method in (
        "debug_traceBlockByNumber",
        "trace_block",
        "admin_peers",
        "personal_listAccounts",
        "txpool_status",
        "eth_newFilter",
        "eth_newBlockFilter",
        "eth_newPendingTransactionFilter",
        "eth_accounts",
        "eth_sendTransaction",
    ):
        code, _ = raw_post({"jsonrpc": "2.0", "id": 1, "method": bad_method, "params": []})
        assert code == 403, f"Expected 403 for {bad_method}, got {code}"

    code, _ = raw_post([
        {"jsonrpc": "2.0", "id": 1, "method": "eth_blockNumber", "params": []},
        {"jsonrpc": "2.0", "id": 2, "method": "debug_traceBlockByNumber", "params": ["0x1"]},
    ])
    assert code == 403, f"Expected 403 for mixed batch payload, got {code}"

    big_batch = [{"jsonrpc": "2.0", "id": i, "method": "eth_blockNumber", "params": []} for i in range(21)]
    code, _ = raw_post(big_batch)
    assert code == 400, f"Expected 400 for >20 batch size, got {code}"
    print("[PASS] 6. Validators have 0 exposed ports; public RPC gateway blocks debug/filters/wallet/oversized-batch")


def check_7_fault_tolerance() -> None:
    before = int(rpc("eth_blockNumber"), 16)
    fin_before = int(rpc("eth_getBlockByNumber", ["finalized", False])["number"], 16)
    run_cmd(["docker", "kill", "kron-validator-3"])
    time.sleep(6)
    during = int(rpc("eth_blockNumber"), 16)
    fin_during = int(rpc("eth_getBlockByNumber", ["finalized", False])["number"], 16)
    assert during >= before + 3, f"Chain stalled after killing validator-3: {before} -> {during}"
    assert fin_during > fin_before, f"Finality stalled after killing validator-3: {fin_before} -> {fin_during}"

    run_cmd(["docker", "start", "kron-validator-3"])
    caught_up = False
    for _ in range(15):
        time.sleep(1)
        try:
            v3_num = int(
                run_cmd(["docker", "exec", "kron-validator-3", "geth", "attach", "--exec", "eth.blockNumber", "/data/geth.ipc"])
            )
            cluster_num = int(rpc("eth_blockNumber"), 16)
            if cluster_num - v3_num <= 2:
                caught_up = True
                break
        except Exception:
            pass
    assert caught_up, "validator-3 failed to catch up within 15s"
    print(f"[PASS] 7. Survived validator-3 kill ({before}->{during}, finalized {fin_before}->{fin_during}) and auto-recovered")


def parse_mib(val: str) -> float:
    m = re.match(r"([0-9.]+)\s*(B|KiB|MiB|GiB|kB|MB|GB)", val.strip())
    if not m:
        return 0.0
    num, unit = float(m.group(1)), m.group(2)
    scale = {"B": 1 / 1048576, "KiB": 1 / 1024, "kB": 1 / 1000, "MiB": 1.0, "MB": 0.9537, "GiB": 1024.0, "GB": 953.67}
    return num * scale[unit]


def check_8_archive_trace_and_memory(tx_hash: str) -> None:
    # Verify internal loopback archive-rpc supports callTracer for external Blockscout project.
    trace = rpc("debug_traceTransaction", [tx_hash, {"tracer": "callTracer"}], url=INTERNAL_ARCHIVE_URL)
    assert trace.get("type") == "CALL" and trace.get("calls"), f"Unexpected trace result: {trace}"

    stats_out = run_cmd(["docker", "stats", "--no-stream", "--format", "{{.Name}}|{{.MemUsage}}|{{.CPUPerc}}"])
    val_mibs = {}
    biz_mibs = {}
    for line in stats_out.splitlines():
        name, mem_usage, cpu = line.split("|")
        used = parse_mib(mem_usage.split("/")[0])
        if name.startswith("kron-validator-"):
            val_mibs[name] = used
        elif name.startswith("kron-"):
            biz_mibs[name] = used
        print(f"       {name:20s} MEM={mem_usage:22s} CPU={cpu}")

    for name, mib in val_mibs.items():
        assert mib < 1536, f"{name} exceeded 1.5 GiB RSS ({mib:.1f} MiB)"
    biz_total = sum(biz_mibs.values())
    assert biz_total < 1536, f"4th-server chain side exceeded 1.5 GiB RSS ({biz_total:.1f} MiB)"
    print(
        f"[PASS] 8. Internal archive debug_traceTransaction OK (ready for external Blockscout); "
        f"4th-server chain RAM={biz_total:.1f} MiB (leaves >6.5 GiB on 4C8G)"
    )


def main() -> None:
    env = load_env()
    vals = [env["VAL1_ADDR"], env["VAL2_ADDR"], env["VAL3_ADDR"]]
    treasury = env["TREASURY_ADDR"]

    check_1_chain_and_interval()
    check_2_premine_and_supply(treasury, vals)
    tx_hash = check_3_and_4_rewards_and_predeploys(vals)
    check_5_epoch_and_finality()
    check_6_security_isolation()
    check_7_fault_tolerance()
    check_8_archive_trace_and_memory(tx_hash)
    print("\nALL 8 KRON PURE-CHAIN DEVNET ACCEPTANCE CHECKS PASSED!")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"\n[FAIL] {exc}", file=sys.stderr)
        sys.exit(1)
