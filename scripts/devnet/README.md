# StarsVPN Devnet Scripts (M1)

**Status:** PROPOSED ([SPEC-CANON.md §0](../../SPEC-CANON.md)) · **Milestone:**
[ROADMAP.md M1](../../docs/ROADMAP.md) · **Design authority:**
[genesis-config.md](../../docs/blockchain/genesis-config.md) ·
[gas-and-fees.md](../../docs/blockchain/gas-and-fees.md) ·
[blockchain-testing.md](../../docs/testing/blockchain-testing.md)

## Files

| File | Purpose |
|---|---|
| `check_genesis.py` | Stdlib-only static validator: candidate chain id, exact 21,000,000 STV sum, no minting precompile, candidate STV fee config, Warp config, duplicate-address detection on raw JSON, address casing (lowercase or valid EIP-55). |
| `genesis.dev.json` | Dev genesis that passes the checker: chain id 42661, the seven documented pools, candidate fee config, `warpConfig`. |
| `start-devnet.sh` | Boots a throwaway local AvalancheGo + Subnet-EVM devnet: binary checks, env exports, disposable datadir, genesis validation, node start, subnet/blockchain creation, RPC readback, cleanup on exit. |

## What "validated genesis" means — and does not mean

A genesis passes when it satisfies the content decisions the repository fixes: chain id
equal to the candidate `42661`; allocations summing to exactly `21000000000000000000000000`
wei; no `*minter*` section, no `precompile` entry naming a minter, and no entry at the
Native Minter address `0x0200000000000000000000000000000000000001`
([acp-99-integration.md §8](../../docs/validators/acp-99-integration.md)); the candidate STV
fee values of [gas-and-fees.md §4.2](../../docs/blockchain/gas-and-fees.md); `warpConfig`
present; no duplicate allocation address; valid address casing.

It does **not** mean the genesis is ratified, audited, or release-compatible. Subnet-EVM
genesis keys are release-dependent and must be read from the pinned release
([genesis-config.md §4.1, §4.3](../../docs/blockchain/genesis-config.md)); the fee-config key
spellings accepted are candidate spellings. Per-pool wei-for-wei conformance is printed by
`--pretty` for review; the enforced invariant is the exact sum. The checksum and
cross-machine reproducibility policy ([genesis-config.md §4.4](../../docs/blockchain/genesis-config.md))
is not implemented here.

## Dev-only deterministic allocation addresses

Pool account addresses are an open decision
([genesis-config.md §4.2](../../docs/blockchain/genesis-config.md)). The dev genesis uses
dev-only deterministic addresses — `sha256("starsvpn-devnet:<label>")`, first 20 bytes,
EIP-55 checksummed — with no production meaning:

| Pool | Address | STV |
|---|---|---|
| Provider rewards | `0xA63675A59Be5cc89FcaFd36BaAf8e1371fa8918D` | 8,400,000 |
| Ecosystem & community | `0xb7676D3b1a9B38Ea539F1907B999074c7c77973F` | 3,150,000 |
| Treasury | `0xa91FaCbA2eA079eC1945831b2BEd89D303f46fe5` | 3,150,000 |
| Team & contributors | `0x38F9B83bD9E1C4531c01A6AF305F77731dd834DB` | 2,520,000 |
| Early community | `0xF9fC5c87B58537EFeAE36E58Eb333DcA209ffDfa` | 2,100,000 |
| Liquidity | `0xC30a2291B8A3464E3951eC2cA07667E28603bb5d` | 1,050,000 |
| Security & research | `0x596Eb5d74300723BeDF5FA60E49Adcc48CE80Bb0` | 630,000 |
| **Total** | | **21,000,000** |

## Honest status

No devnet has ever run in this repository. No AvalancheGo or Subnet-EVM release is pinned
([genesis-config.md §4.3](../../docs/blockchain/genesis-config.md)), the binaries are not
vendored, and every node flag or JSON-RPC method that cannot be verified locally is marked
`CANDIDATE` with the documentation URL to verify it against.

## Running

```bash
python3 scripts/devnet/check_genesis.py scripts/devnet/genesis.dev.json --pretty
bash scripts/devnet/start-devnet.sh
```

`start-devnet.sh` requires `avalanchego`, `subnet-evm`, `curl`, and `python3` on `PATH` and
fails fast otherwise. It exports the `STARS_*` variables named by
`contracts/script/Deploy.s.sol` (dev-only stand-ins), validates the genesis before boot,
prints the RPC URL and chain id read back from the network, and removes its datadir on
exit.

## Next commands

1. Pin the AvalancheGo + Subnet-EVM + icm-contracts release triplet
   ([genesis-config.md §4.3](../../docs/blockchain/genesis-config.md)).
2. Verify every `CANDIDATE` flag and the candidate fee-config key spellings against that
   release.
3. Re-run the two commands above on the pinned pair.
4. Wire `check_genesis.py` into CI per
   [blockchain-testing.md §4.2, §4.8](../../docs/testing/blockchain-testing.md).
