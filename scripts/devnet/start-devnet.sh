#!/usr/bin/env bash
#
# start-devnet.sh — boot a local, throwaway StarsVPN devnet on this machine.
#
# Status: PROPOSED (M1 tooling, SPEC-CANON.md §0). No devnet has ever been run
# in this repository: no AvalancheGo or Subnet-EVM release is pinned
# (docs/blockchain/genesis-config.md §4.3) and the binaries are not vendored.
# Every command-line flag and JSON-RPC method below that cannot be verified in
# this repository is marked CANDIDATE and must be confirmed against the pinned
# release before this script is trusted.
#
# What it does:
#   1. fails fast when a required binary is missing;
#   2. exports the environment variables named by the repository's deploy
#      script (contracts/script/Deploy.s.sol), with dev-only stand-in values;
#   3. creates a disposable data directory under ${TMPDIR:-/tmp}/starsvpn-devnet;
#   4. writes the dev genesis (scripts/devnet/genesis.dev.json) into it and
#      validates it with scripts/devnet/check_genesis.py;
#   5. installs the subnet-evm binary as a VM plugin and starts avalanchego;
#   6. waits (bounded) for the node JSON-RPC, creates a subnet and a blockchain
#      carrying the genesis, waits (bounded) for the L1 endpoint;
#   7. prints the RPC URL and the chain id read back from the network, then
#      keeps the node in the foreground until interrupted;
#   8. traps EXIT/INT/TERM to stop the node and delete the data directory.
#
# Usage:
#   bash scripts/devnet/start-devnet.sh
#
# Stop the devnet with Ctrl-C. Nothing persists between runs.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

CHAIN_ID_CANDIDATE=42661 # candidate — SPEC-CANON.md §2
HTTP_HOST=127.0.0.1
HTTP_PORT=9650
NODE_RPC_URL="http://${HTTP_HOST}:${HTTP_PORT}"
DATADIR_ROOT="${TMPDIR:-/tmp}/starsvpn-devnet"

# ---------------------------------------------------------------------------
# Fail fast on missing binaries (no binaries are vendored in this repository)
# ---------------------------------------------------------------------------

require_binary() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "ERROR: required binary '$1' was not found on PATH." >&2
    echo "       This repository does not vendor node software. Install an official" >&2
    echo "       release pair per docs/blockchain/genesis-config.md §4.3 (pinning" >&2
    echo "       procedure) and make sure '$1' is on PATH, then re-run." >&2
    exit 1
  fi
}

require_binary avalanchego
require_binary subnet-evm
require_binary curl
require_binary python3

# ---------------------------------------------------------------------------
# Environment variables named by the repository
# ---------------------------------------------------------------------------
# The four STARS_* variables below are the ones contracts/script/Deploy.s.sol
# reads. No multisig or pool contracts exist on this devnet, so the values are
# dev-only stand-ins: the deterministic dev pool addresses of genesis.dev.json
# (derivation documented in scripts/devnet/README.md). Never reuse these
# addresses in any other environment.
export STARS_LAUNCH_MULTISIG="0xa91FaCbA2eA079eC1945831b2BEd89D303f46fe5"       # treasury pool (stand-in)
export STARS_VALIDATOR_REWARDS_POOL="0xA63675A59Be5cc89FcaFd36BaAf8e1371fa8918D" # provider-rewards pool (stand-in)
export STARS_SECURITY_RESERVE_POOL="0x596Eb5d74300723BeDF5FA60E49Adcc48CE80Bb0"  # security & research pool (stand-in)
export STARS_ECOSYSTEM_POOL="0xb7676D3b1a9B38Ea539F1907B999074c7c77973F"        # ecosystem & community pool (stand-in)
# Devnet conventions of this script (not documented anywhere else):
export STARS_CHAIN_ID="${CHAIN_ID_CANDIDATE}"
export STARS_GENESIS_FILE="${SCRIPT_DIR}/genesis.dev.json"

# ---------------------------------------------------------------------------
# Disposable data directory, genesis, and VM plugin
# ---------------------------------------------------------------------------

mkdir -p "${DATADIR_ROOT}"
DATADIR="$(mktemp -d "${DATADIR_ROOT}/run.XXXXXX")"
PLUGIN_DIR="${DATADIR}/plugins"
mkdir -p "${PLUGIN_DIR}"
cp "${STARS_GENESIS_FILE}" "${DATADIR}/genesis.json"
cp "$(command -v subnet-evm)" "${PLUGIN_DIR}/subnet-evm"
export STARS_DATADIR="${DATADIR}"

echo "validating genesis before boot"
python3 "${SCRIPT_DIR}/check_genesis.py" "${DATADIR}/genesis.json" --pretty

# ---------------------------------------------------------------------------
# Start avalanchego with the Subnet-EVM VM
# ---------------------------------------------------------------------------
# CANDIDATE: every flag below is unverified in this repository (no release is
# pinned). Verify each flag against the pinned release before trusting it:
#   https://github.com/ava-labs/avalanchego#command-line-flags
#   https://build.avax.network/docs/avalanche-l1s
avalanchego \
  --data-dir "${DATADIR}" \
  --plugin-dir "${PLUGIN_DIR}" \
  --network-id local \
  --staking-enabled=false \
  --snow-sample-size 1 \
  --snow-quorum-size 1 \
  --http-host "${HTTP_HOST}" \
  --http-port "${HTTP_PORT}" \
  >"${DATADIR}/avalanchego.log" 2>&1 &
NODE_PID=$!
echo "avalanchego started (pid ${NODE_PID}); log: ${DATADIR}/avalanchego.log"

# ---------------------------------------------------------------------------
# Cleanup on exit
# ---------------------------------------------------------------------------

cleanup() {
  local status=$?
  if [[ -n "${NODE_PID:-}" ]] && kill -0 "${NODE_PID}" 2>/dev/null; then
    kill "${NODE_PID}" 2>/dev/null || true
    wait "${NODE_PID}" 2>/dev/null || true
  fi
  rm -rf "${DATADIR}"
  exit "${status}"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 141' PIPE
trap 'exit 143' TERM

# ---------------------------------------------------------------------------
# Bounded wait for the node JSON-RPC endpoint
# ---------------------------------------------------------------------------

echo "waiting for avalanchego JSON-RPC at ${NODE_RPC_URL} (bounded, 60 tries)"
node_ready=0
for _ in $(seq 1 60); do
  if curl -fsS -m 2 -X POST -H 'content-type: application/json' \
       --data '{"jsonrpc":"2.0","id":1,"method":"info.getNodeID","params":[]}' \
       "${NODE_RPC_URL}/ext/info" >/dev/null 2>&1; then
    node_ready=1
    break
  fi
  if ! kill -0 "${NODE_PID}" 2>/dev/null; then
    echo "ERROR: avalanchego exited during startup; inspect ${DATADIR}/avalanchego.log" >&2
    exit 1
  fi
  sleep 1
done
if [[ "${node_ready}" -ne 1 ]]; then
  echo "ERROR: avalanchego JSON-RPC did not become ready after 60 tries; inspect ${DATADIR}/avalanchego.log" >&2
  exit 1
fi
echo "node JSON-RPC is ready"

# ---------------------------------------------------------------------------
# Create the subnet and the blockchain carrying the validated genesis
# ---------------------------------------------------------------------------
# CANDIDATE: these JSON-RPC methods and their parameters are unverified in
# this repository. Verify against the pinned release:
#   https://build.avax.network/docs/api
#   https://build.avax.network/docs/avalanche-l1s

rpc_call() {
  # $1 = endpoint URL, $2 = JSON-RPC method, $3 = params as a JSON string
  python3 - "$1" "$2" "$3" <<'PY'
import json
import sys
import urllib.request

url, method, params = sys.argv[1], sys.argv[2], sys.argv[3]
body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method,
                   "params": json.loads(params)}).encode()
request = urllib.request.Request(url, data=body,
                                 headers={"content-type": "application/json"})
try:
    with urllib.request.urlopen(request, timeout=30) as response:
        payload = json.load(response)
except Exception as exc:
    print("RPC-ERROR: %s" % exc, file=sys.stderr)
    sys.exit(1)
if "error" in payload:
    print("RPC-ERROR: %s" % payload["error"], file=sys.stderr)
    sys.exit(1)
print(json.dumps(payload.get("result")))
PY
}

extract_id() {
  # reads the RPC result JSON on stdin; $1 = comma-separated candidate keys
  python3 -c '
import json, sys
result = json.load(sys.stdin)
keys = sys.argv[1].split(",")
if isinstance(result, dict):
    for key in keys:
        if key in result:
            print(result[key])
            sys.exit(0)
    print("no key %s in RPC result %s" % (keys, result), file=sys.stderr)
    sys.exit(1)
print(result)
' "$1"
}

echo "creating subnet (candidate JSON-RPC, see CANDIDATE note above)"
SUBNET_ID="$(rpc_call "${NODE_RPC_URL}/ext/bc/P" "platform.createSubnet" '{}' \
             | extract_id "id,subnetID")"
echo "subnet id: ${SUBNET_ID}"

echo "creating blockchain with the Subnet-EVM VM and the validated genesis"
CHAIN_CREATE_PARAMS="$(python3 -c '
import json, sys
genesis = json.load(open(sys.argv[1]))
print(json.dumps({"subnetID": sys.argv[2], "vmName": "subnet-evm",
                  "genesisData": genesis}))
' "${DATADIR}/genesis.json" "${SUBNET_ID}")"
BLOCKCHAIN_ID="$(rpc_call "${NODE_RPC_URL}/ext/bc/P" "platform.createBlockchain" \
                  "${CHAIN_CREATE_PARAMS}" | extract_id "blockchainID,id")"
echo "blockchain id: ${BLOCKCHAIN_ID}"

L1_RPC_URL="${NODE_RPC_URL}/ext/bc/${BLOCKCHAIN_ID}/rpc"
export STARS_RPC_URL="${L1_RPC_URL}"

# ---------------------------------------------------------------------------
# Bounded wait for the L1 endpoint, then read back the chain id
# ---------------------------------------------------------------------------

echo "waiting for the L1 JSON-RPC at ${L1_RPC_URL} (bounded, 60 tries)"
CHAIN_ID_HEX=""
for _ in $(seq 1 60); do
  CHAIN_ID_HEX="$(curl -fsS -m 2 -X POST -H 'content-type: application/json' \
    --data '{"jsonrpc":"2.0","id":1,"method":"eth_chainId","params":[]}' \
    "${L1_RPC_URL}" 2>/dev/null \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["result"])' 2>/dev/null || true)"
  if [[ -n "${CHAIN_ID_HEX}" ]]; then
    break
  fi
  sleep 1
done
if [[ -z "${CHAIN_ID_HEX}" ]]; then
  echo "ERROR: the L1 JSON-RPC endpoint did not answer eth_chainId after 60 tries" >&2
  exit 1
fi
CHAIN_ID_DEC=$((16#${CHAIN_ID_HEX#0x}))
echo "RPC URL : ${L1_RPC_URL}"
echo "chain id: ${CHAIN_ID_DEC} (hex ${CHAIN_ID_HEX})"
if [[ "${CHAIN_ID_DEC}" -ne "${STARS_CHAIN_ID}" ]]; then
  echo "ERROR: chain id ${CHAIN_ID_DEC} does not match the expected candidate ${STARS_CHAIN_ID}" >&2
  exit 1
fi

echo "devnet is up; press Ctrl-C to stop (the EXIT trap stops the node and deletes ${DATADIR})"
wait "${NODE_PID}"
