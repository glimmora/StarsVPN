#!/usr/bin/env python3
"""check_genesis.py — static validator for a StarsVPN Subnet-EVM genesis JSON.

Status: PROPOSED (M1 tooling, SPEC-CANON.md §0). No genesis artifact has been
validated against a pinned Subnet-EVM release yet; the exact genesis JSON keys
are release-dependent and must be read from the pinned release
(docs/blockchain/genesis-config.md §4.1, §4.3). This checker validates the
content decisions the repository does fix.

Checks (exit status 1 on any failure, 0 on success):

  (a) config.chainId equals the candidate chain id 42661 (SPEC-CANON.md §2);
      override with --expect-chain-id for a future finalized value.
  (b) the sum of all allocation balances equals exactly 21000000 * 10^18 wei
      (21,000,000 STV, 18 decimals — hard invariant, SPEC-CANON.md §2). The
      sum and the delta are printed on failure.
  (c) no minting precompile is enabled: no `*minter*` config section, no
      `precompile` entry naming a minter, and no address-keyed entry at the
      Native Minter address 0x0200000000000000000000000000000000000001
      (docs/validators/acp-99-integration.md §8, citing upstream sources
      [S9], [S10], [S15]). Only the Warp precompile
      (0x0200000000000000000000000000000000000005, same document §3) is
      sanctioned at genesis (docs/blockchain/genesis.md §4.3); a warpConfig
      section with blockTimestamp and requirePrimaryNetworkSigners is
      required (docs/validators/acp-99-integration.md §5).
  (d) the fee configuration is present and carries the candidate STV values
      of docs/blockchain/gas-and-fees.md §4.2: block gas limit 15,000,000,
      target block gas 8,000,000, target block rate 2 seconds, minimum base
      fee 25 gwei STV (25 * 10^9 wei). Fee values are integer wei of the
      native STV asset (18 decimals); the fee-config key spellings accepted
      here are candidate spellings and must be confirmed against the pinned
      release. The base-fee adjustment bounds are deliberately not checked:
      the register records them as open (upstream default of the pinned
      release, docs/blockchain/genesis-config.md §4.1).
  (e) no duplicate allocation address. Duplicate JSON keys are detected on
      the raw text, before Python dict parsing silently collapses them.
  (f) every allocation address is 0x followed by 40 hex characters, either
      all-lowercase or valid EIP-55 mixed-case checksum casing; any other
      mixed case is rejected.

Usage:
    python3 scripts/devnet/check_genesis.py <genesis.json> [--pretty]
    python3 scripts/devnet/check_genesis.py <genesis.json> --expect-chain-id 42661

Standard library only (Python 3.8+). The EIP-55 checksum verification needs
Keccak-256, which hashlib does not provide, so a small Keccak-f[1600]
implementation is included below and exercised only for mixed-case
addresses.
"""

import argparse
import json
import re
import sys

# ---------------------------------------------------------------------------
# Documented constants (candidate values are labeled per SPEC-CANON.md §0)
# ---------------------------------------------------------------------------

CANDIDATE_CHAIN_ID = 42661  # candidate — SPEC-CANON.md §2, genesis.md §4.1
STV_DECIMALS = 18
MAX_SUPPLY_STV = 21000000
ALLOCATION_TOTAL_WEI = MAX_SUPPLY_STV * (10 ** STV_DECIMALS)

# Native Minter precompile address — docs/validators/acp-99-integration.md §8
# (upstream citations [S9], [S10], [S15] in that document).
# Checks (b) and (c) — exact 21,000,000 STV supply created at genesis and no
# minting precompile — enforce the invariant that blocks the upstream
# NativeTokenStakingManager verbatim (its reward path mints on every withdrawal):
# see ADR-0005 §Conflict resolution (docs/adr/0005-native-staking-manager.md).
NATIVE_MINTER_ADDRESS = "0x0200000000000000000000000000000000000001"
# Warp Messenger precompile address — docs/validators/acp-99-integration.md §3
# (upstream citations [S4], [S28] in that document).
WARP_MESSENGER_ADDRESS = "0x0200000000000000000000000000000000000005"

# Candidate fee values — docs/blockchain/gas-and-fees.md §4.2.
CANDIDATE_BLOCK_GAS_LIMIT = 15000000
CANDIDATE_TARGET_GAS = 8000000
CANDIDATE_TARGET_BLOCK_RATE = 2
CANDIDATE_MIN_BASE_FEE_WEI = 25 * (10 ** 9)  # 25 gwei STV

ADDRESS_RE = re.compile(r"^0x[0-9a-fA-F]{40}$")

# ---------------------------------------------------------------------------
# Keccak-256 (EIP-55 needs the original Keccak padding, not NIST SHA-3)
# ---------------------------------------------------------------------------

_MASK = (1 << 64) - 1
_RC = [
    0x0000000000000001, 0x0000000000008082, 0x800000000000808A,
    0x8000000080008000, 0x000000000000808B, 0x0000000080000001,
    0x8000000080008081, 0x8000000000008009, 0x000000000000008A,
    0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
    0x000000008000808B, 0x800000000000008B, 0x8000000000008089,
    0x8000000000008003, 0x8000000000008002, 0x8000000000000080,
    0x000000000000800A, 0x800000008000000A, 0x8000000080008081,
    0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
]
_ROT = [
    [0, 36, 3, 41, 18],
    [1, 44, 10, 45, 2],
    [62, 6, 43, 15, 61],
    [28, 55, 25, 21, 56],
    [27, 20, 39, 8, 14],
]


def _rol(value, shift):
    return ((value << shift) | (value >> (64 - shift))) & _MASK if shift else value


def _keccak_f1600(state):
    for round_constant in _RC:
        # theta
        c = [state[x] ^ state[x + 5] ^ state[x + 10] ^ state[x + 15] ^ state[x + 20]
             for x in range(5)]
        d = [c[(x - 1) % 5] ^ _rol(c[(x + 1) % 5], 1) for x in range(5)]
        for x in range(5):
            for y in range(5):
                state[x + 5 * y] ^= d[x]
        # rho and pi
        b = [0] * 25
        for x in range(5):
            for y in range(5):
                b[y + 5 * ((2 * x + 3 * y) % 5)] = _rol(state[x + 5 * y], _ROT[x][y])
        # chi
        for x in range(5):
            for y in range(5):
                state[x + 5 * y] = b[x + 5 * y] ^ (
                    (~b[(x + 1) % 5 + 5 * y]) & b[(x + 2) % 5 + 5 * y]
                ) & _MASK
        # iota
        state[0] ^= round_constant
    return state


def keccak256(data):
    """Return the Keccak-256 digest of `data` as 32 bytes."""
    rate = 136  # bytes; Keccak-256 rate
    padded = bytearray(data)
    pad_len = rate - (len(padded) % rate)
    if pad_len == 1:
        padded.append(0x81)
    else:
        padded.append(0x01)
        padded.extend(b"\x00" * (pad_len - 2))
        padded.append(0x80)
    state = [0] * 25
    for offset in range(0, len(padded), rate):
        block = padded[offset:offset + rate]
        for i in range(rate // 8):
            state[i] ^= int.from_bytes(block[8 * i:8 * i + 8], "little")
        _keccak_f1600(state)
    return b"".join(state[i].to_bytes(8, "little") for i in range(4))[:32]


def eip55_checksum(address_lower):
    """Return the EIP-55 checksummed form of a lowercase 0x address."""
    body = address_lower[2:]
    digest = keccak256(body.encode("ascii")).hex()
    chars = []
    for i, char in enumerate(body):
        if char in "abcdef" and int(digest[i], 16) >= 8:
            chars.append(char.upper())
        else:
            chars.append(char)
    return "0x" + "".join(chars)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

class GenesisError(Exception):
    """A fatal problem that prevents the checks from running."""


def parse_int(value, what):
    """Parse a genesis integer (JSON number, decimal string, or 0x string)."""
    if isinstance(value, bool):
        raise ValueError("%s: boolean is not a valid integer" % what)
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        text = value.strip()
        if text.lower().startswith("0x"):
            return int(text, 16)
        if text.isdigit():
            return int(text, 10)
    raise ValueError("%s: %r is not an integer" % (what, value))


def balance_of(entry):
    """Return the wei balance of one alloc entry (geth-style object or scalar)."""
    if isinstance(entry, dict):
        if "balance" not in entry:
            raise ValueError("alloc entry object has no 'balance' field")
        return parse_int(entry["balance"], "alloc balance")
    return parse_int(entry, "alloc balance")


def format_stv(wei):
    """Format a wei amount in STV with thousands separators."""
    if wei % (10 ** STV_DECIMALS) == 0:
        return "{:,}".format(wei // (10 ** STV_DECIMALS))
    whole, rem = divmod(wei, 10 ** STV_DECIMALS)
    return "{:,}.{}".format(whole, str(rem).rjust(STV_DECIMALS, "0").rstrip("0"))


def is_disabled_minter_section(value):
    """Treat null, empty object, and false as the only verified disabled states."""
    return value is None or value == {} or value is False


def walk_precompiles(node, path, failures):
    """Walk `config` recursively for minting-precompile enablement."""
    if isinstance(node, dict):
        for key, value in node.items():
            key_lower = str(key).lower()
            child_path = "%s/%s" % (path, key)
            if ADDRESS_RE.match(str(key)):
                address = str(key).lower()
                if address == NATIVE_MINTER_ADDRESS:
                    failures.append(
                        "(c) minting precompile enabled at the Native Minter address "
                        "%s (%s); the repository forbids any mint authority "
                        "(docs/blockchain/genesis-config.md §4.1, "
                        "docs/validators/acp-99-integration.md §8)" % (key, child_path))
                elif "precompile" in path.lower() and address != WARP_MESSENGER_ADDRESS:
                    failures.append(
                        "(c) precompile entry at %s (%s) is not the Warp Messenger "
                        "(%s); only Warp is sanctioned at genesis "
                        "(docs/blockchain/genesis.md §4.3)"
                        % (key, child_path, WARP_MESSENGER_ADDRESS))
            if "minter" in key_lower and not is_disabled_minter_section(value):
                failures.append(
                    "(c) minting precompile section %r at %s is present and enabled; "
                    "the native-minter sections must be absent or disabled "
                    "(docs/blockchain/genesis.md §4.3)" % (key, child_path))
            if key_lower == "precompile" and isinstance(value, str) \
                    and "minter" in value.lower():
                failures.append(
                    "(c) precompile entry %r at %s names a minter; the repository "
                    "forbids the native and contract native minter precompiles "
                    "(docs/blockchain/subnet-evm.md §4.3)" % (value, child_path))
            walk_precompiles(value, child_path, failures)
    elif isinstance(node, list):
        for index, value in enumerate(node):
            walk_precompiles(value, "%s[%d]" % (path, index), failures)


def load_genesis(path):
    """Load the genesis JSON, recording duplicate keys before they collapse."""
    duplicates = []

    def pairs_hook(pairs):
        seen = {}
        for key, value in pairs:
            if key in seen:
                duplicates.append(key)
            seen[key] = value
        return seen

    try:
        with open(path, "r", encoding="utf-8") as handle:
            text = handle.read()
    except OSError as exc:
        raise GenesisError("cannot read %s: %s" % (path, exc))
    try:
        data = json.loads(text, object_pairs_hook=pairs_hook)
    except ValueError as exc:
        raise GenesisError("invalid JSON in %s: %s" % (path, exc))
    return data, duplicates


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

def check_chain_id(config, expected, failures):
    if not isinstance(config, dict):
        failures.append("(a) 'config' is missing or not an object")
        return None
    if "chainId" not in config:
        failures.append("(a) config.chainId is missing")
        return None
    try:
        chain_id = parse_int(config["chainId"], "config.chainId")
    except ValueError as exc:
        failures.append("(a) %s" % exc)
        return None
    if chain_id != expected:
        failures.append(
            "(a) config.chainId is %s but %s is expected (candidate chain id, "
            "SPEC-CANON.md §2; override with --expect-chain-id)"
            % (chain_id, expected))
    return chain_id


def check_alloc(data, failures, report):
    alloc = data.get("alloc")
    if not isinstance(alloc, dict) or not alloc:
        failures.append("(b) 'alloc' is missing, not an object, or empty")
        return
    total = 0
    sum_ok = True
    for address, entry in alloc.items():
        try:
            amount = balance_of(entry)
            total += amount
            report["alloc"].append((address, amount))
        except ValueError as exc:
            failures.append("(b) allocation %s: %s" % (address, exc))
            sum_ok = False
    report["alloc_sum"] = total
    if sum_ok:
        if total == ALLOCATION_TOTAL_WEI:
            report["alloc_sum_ok"] = True
        else:
            delta = total - ALLOCATION_TOTAL_WEI
            sign = "+" if delta >= 0 else "-"
            failures.append(
                "(b) allocation sum is %s wei (%s STV) but must be exactly %s wei "
                "(21,000,000 STV); delta %s%s wei (%s%s STV)"
                % ("{:,}".format(total), format_stv(total),
                   "{:,}".format(ALLOCATION_TOTAL_WEI), sign,
                   "{:,}".format(abs(delta)), sign, format_stv(abs(delta))))


def check_alloc_addresses(alloc, failures):
    for address in alloc:
        text = str(address)
        if not ADDRESS_RE.match(text):
            failures.append(
                "(f) allocation address %r is not 0x followed by 40 hex characters"
                % text)
            continue
        body = text[2:]
        if body == body.lower():
            continue  # all-lowercase is accepted
        if eip55_checksum(text.lower()) != text:
            failures.append(
                "(f) allocation address %s has mixed case that is not a valid "
                "EIP-55 checksum; use all-lowercase or correct checksum casing"
                % text)


def check_precompiles(config, failures, report):
    walk_precompiles(config, "config", failures)
    warp = config.get("warpConfig") if isinstance(config, dict) else None
    report["warp_config"] = warp if isinstance(warp, dict) else None
    if not isinstance(warp, dict):
        failures.append(
            "(c) config.warpConfig is missing; Warp messaging support is required "
            "at genesis (docs/blockchain/genesis.md §4.3, "
            "docs/validators/acp-99-integration.md §5)")
        return
    if "blockTimestamp" not in warp:
        failures.append("(c) config.warpConfig.blockTimestamp is missing")
    else:
        try:
            if parse_int(warp["blockTimestamp"], "warpConfig.blockTimestamp") < 0:
                failures.append("(c) config.warpConfig.blockTimestamp is negative")
        except ValueError as exc:
            failures.append("(c) %s" % exc)
    if "requirePrimaryNetworkSigners" not in warp:
        failures.append("(c) config.warpConfig.requirePrimaryNetworkSigners is missing")
    elif not isinstance(warp["requirePrimaryNetworkSigners"], bool):
        failures.append(
            "(c) config.warpConfig.requirePrimaryNetworkSigners must be a boolean")


def _fee_field(fee_config, names, failures):
    for name in names:
        if name in fee_config:
            return name, fee_config[name]
    failures.append(
        "(d) fee config is missing a field for %s (accepted candidate spellings: %s; "
        "confirm the exact keys against the pinned Subnet-EVM release)"
        % (names[0], ", ".join(names)))
    return None, None


def check_fee_config(config, data, failures, report):
    fee_config = None
    fee_key = None
    for candidate in ("feeConfig", "feeManagerConfig"):
        if candidate in config:
            fee_key = candidate
            fee_config = config[candidate]
            break
    if not isinstance(fee_config, dict):
        failures.append(
            "(d) config.feeConfig is missing or not an object; the STV fee "
            "configuration is required at genesis (docs/blockchain/gas-and-fees.md §4.2)")
        return
    report["fee_config"] = {}
    expectations = [
        (("gasLimit", "blockGasLimit"), CANDIDATE_BLOCK_GAS_LIMIT,
         "block gas limit"),
        (("targetGas", "targetBlockGas"), CANDIDATE_TARGET_GAS, "target block gas"),
        (("targetBlockRate",), CANDIDATE_TARGET_BLOCK_RATE, "target block rate (s)"),
        (("minBaseFee", "minimumBaseFee"), CANDIDATE_MIN_BASE_FEE_WEI,
         "minimum base fee (wei, 25 gwei STV)"),
    ]
    for names, expected, label in expectations:
        name, raw = _fee_field(fee_config, names, failures)
        if name is None:
            continue
        try:
            value = parse_int(raw, "fee config %s" % name)
        except ValueError as exc:
            failures.append("(d) %s" % exc)
            continue
        report["fee_config"][label] = value
        if value < 0:
            failures.append("(d) fee config %s is negative" % name)
        elif value != expected:
            failures.append(
                "(d) fee config %s is %s but the candidate STV value from "
                "docs/blockchain/gas-and-fees.md §4.2 is %s (%s); fee values are "
                "wei of the native STV asset (18 decimals)"
                % (name, "{:,}".format(value), "{:,}".format(expected), label))
    header_gas_limit = data.get("gasLimit")
    if header_gas_limit is None:
        failures.append(
            "(d) header field 'gasLimit' is missing (docs/blockchain/genesis.md §4.1)")
    else:
        try:
            header_value = parse_int(header_gas_limit, "header gasLimit")
            fee_value = report["fee_config"].get("block gas limit")
            if fee_value is not None and header_value != fee_value:
                failures.append(
                    "(d) header gasLimit %s does not match the fee config block gas "
                    "limit %s" % ("{:,}".format(header_value), "{:,}".format(fee_value)))
        except ValueError as exc:
            failures.append("(d) %s" % exc)


def run_checks(data, duplicates, expected_chain_id):
    failures = []
    report = {"alloc": [], "alloc_sum": None, "alloc_sum_ok": False,
              "fee_config": {}, "warp_config": None}
    config = data.get("config") if isinstance(data, dict) else None
    if not isinstance(data, dict):
        failures.append("genesis root is not a JSON object")
        return failures, report

    for key in duplicates:
        in_alloc = isinstance(data.get("alloc"), dict) and key in data["alloc"]
        failures.append(
            "(e) duplicate JSON key %r%s; a duplicated allocation address would "
            "silently overwrite a balance and corrupt the supply invariant"
            % (key, " (allocation address)" if in_alloc else ""))

    report["chain_id"] = check_chain_id(config, expected_chain_id, failures)
    check_alloc(data, failures, report)
    if isinstance(data.get("alloc"), dict):
        check_alloc_addresses(data["alloc"], failures)
    check_precompiles(config, failures, report)
    check_fee_config(config, data, failures, report)
    return failures, report


# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

def print_report_plain(path, report, failures):
    print("genesis: %s" % path)
    print("chain id: %s (candidate %s, SPEC-CANON.md §2)"
          % (report.get("chain_id"), CANDIDATE_CHAIN_ID))
    if report["alloc_sum"] is not None:
        print("alloc sum: %s wei (%s STV), expected %s wei — %s"
              % ("{:,}".format(report["alloc_sum"]), format_stv(report["alloc_sum"]),
                 "{:,}".format(ALLOCATION_TOTAL_WEI),
                 "exact" if report["alloc_sum_ok"] else "MISMATCH"))
    print("alloc entries: %d" % len(report["alloc"]))
    if report["fee_config"]:
        print("fee config: %s" % ", ".join(
            "%s=%s" % (label, "{:,}".format(value))
            for label, value in report["fee_config"].items()))
    print("warp config: %s" % json.dumps(report["warp_config"], sort_keys=True))
    for failure in failures:
        print("FAIL %s" % failure)
    print("result: %s" % ("PASS" if not failures else "FAIL (%d)" % len(failures)))


def print_report_pretty(path, report, failures):
    print("StarsVPN genesis validation — %s" % path)
    print("=" * 72)
    print("chain id          : %s (candidate %s — SPEC-CANON.md §2)"
          % (report.get("chain_id"), CANDIDATE_CHAIN_ID))
    print("allocation        : %d entries" % len(report["alloc"]))
    for address, amount in report["alloc"]:
        print("  %-44s %18s wei  (%s STV)"
              % (address, "{:,}".format(amount), format_stv(amount)))
    if report["alloc_sum"] is not None:
        verdict = "exact" if report["alloc_sum_ok"] else "MISMATCH"
        print("allocation sum    : %s wei (%s STV) — %s against the required "
              "%s wei (21,000,000 STV)"
              % ("{:,}".format(report["alloc_sum"]), format_stv(report["alloc_sum"]),
                 verdict, "{:,}".format(ALLOCATION_TOTAL_WEI)))
    if report["fee_config"]:
        print("fee config (candidate STV values, docs/blockchain/gas-and-fees.md §4.2):")
        for label, value in report["fee_config"].items():
            print("  %-28s %s" % (label, "{:,}".format(value)))
    print("warp config       : %s"
          % json.dumps(report["warp_config"], sort_keys=True))
    print("minting precompile: %s"
          % ("none enabled" if not any(f.startswith("(c)") for f in failures)
             else "SEE FAILURES"))
    print("-" * 72)
    for failure in failures:
        print("FAIL: %s" % failure)
    print("RESULT: %s" % ("PASS — all checks passed" if not failures
                         else "FAIL — %d check(s) failed" % len(failures)))


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Validate a StarsVPN Subnet-EVM genesis JSON (static checks only).")
    parser.add_argument("genesis", help="path to the genesis JSON file")
    parser.add_argument(
        "--expect-chain-id", default=CANDIDATE_CHAIN_ID, type=lambda value: int(value, 0),
        help="expected chain id (default: candidate %d)" % CANDIDATE_CHAIN_ID)
    parser.add_argument(
        "--pretty", action="store_true",
        help="human-readable report instead of one-line-per-check output")
    args = parser.parse_args(argv)

    try:
        data, duplicates = load_genesis(args.genesis)
    except GenesisError as exc:
        print("FAIL: %s" % exc, file=sys.stderr)
        return 1

    failures, report = run_checks(data, duplicates, args.expect_chain_id)
    if args.pretty:
        print_report_pretty(args.genesis, report, failures)
    else:
        print_report_plain(args.genesis, report, failures)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
