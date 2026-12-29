# OllaPilot development

Use ResonantEcho/OllaPilot on GitHub as the authoritative project. Begin with the latest main, README.md and PROJECT.md. Check for concurrent edits and preserve them. Keep the working tree, documentation, architectural decisions and test evidence synchronized. Never force push over other work.

Take responsibility for implementation, architecture and delivery. Delegate independent reviews or implementation when practical. Research uncertain dependencies against upstream sources. Proceed autonomously on routine development and verification. Ask before costs, material risks or irreversible actions, or when requirements cannot reasonably be inferred.

Prioritize reliable local operation, maintainability, security, performance, commercial licensing flexibility and cost. Avoid unnecessary packages. Review licensing before redistribution. Keep user data, credentials, logs and machine-specific paths out of Git.

Run the verification steps in PROJECT.md. Verify a native build before declaring a release ready. Distinguish simulated tests, successful native builds and live service tests. Record pending work and blockers for the next session.

## Build hold

Track pending changes under Unreleased in CHANGELOG.md. Wait for explicit user direction before starting any build. While the hold is active include [skip ci] in commit messages to avoid automatic Actions builds. Leave Swift tests queued for the next authorized build.
