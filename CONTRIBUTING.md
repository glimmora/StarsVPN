# Contributing to StarsVPN

The canonical, complete contributing guide lives at
[docs/CONTRIBUTING.md](docs/CONTRIBUTING.md). Read it before opening your first issue or pull
request; for security issues follow [SECURITY.md](SECURITY.md) instead — never a public issue.

**Summary:** StarsVPN is a pre-alpha (v0.1.0) engineering project — one sovereign Avalanche L1
with native STV, Quill-ready post-quantum smart accounts, and a three-plane decentralized
multi-hop VPN. Start from [SPEC-CANON.md](SPEC-CANON.md), the single coordination artifact that
wins over every other file until superseded by an accepted ADR. Write in English. Documentation
under `docs/` must follow the documentation standard in [SPEC-CANON.md](SPEC-CANON.md) §12, and
every architectural change requires an ADR ([docs/adr/README.md](docs/adr/README.md)). Pull
requests must pass CI (Foundry for `contracts/`, cargo fmt/clippy/test for `node/`, gitleaks for
secrets), must contain no secrets, and must carry honest status labels — never claim code is
implemented, audited, or deployed when it is not. Professional conduct is expected at all times.
By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
