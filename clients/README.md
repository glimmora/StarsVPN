# Platform clients

Status: **PROPOSED** — platform applications are planned for milestone M3+ (see `docs/ROADMAP.md`).

Planned stacks (canonical, see `SPEC-CANON.md` §9):

| Platform | Stack |
|---|---|
| Android | Kotlin + `VpnService` |
| Windows  | Rust + WinTun, native service |
| Linux    | Rust + systemd + nftables, CLI-first |
| iOS      | Swift + NetworkExtension |

All platforms share one protocol (`docs/clients/client-protocol.md`), one negotiation format and
one contract ABI set. Per-platform design documents live under `docs/clients/`.
