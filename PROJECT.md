# Engineering handoff

## Current state

OllaPilot 0.1 is a source preview. The dashboard installs, starts and stops managed services, checks versions, opens local endpoints and reads logs. Installation includes dependency checks, storage allowances and a confirmation sheet. Updates are informational. No automatic upgrades or migration.

## Decisions

* SwiftUI targets Apple Silicon on macOS 14 and later. Use the same build script for development and CI so both exercise the helper, bundle structure and ad hoc signature.
* Use Homebrew for Ollama and a dedicated uv environment with Python 3.12 for Open WebUI. Download dependencies on demand. Keep each service separate from the dashboard and review upstream licensing before bundling packages or models.
* Keep managed listeners on loopback. Monitor external services without terminating them. Only stop processes started by this app.
* Preserve data separately from the Python environment. A stale launcher with missing Python or package metadata gets repair instructions. Never remove a user's environment or data automatically.
* The storage allowances are preliminary. Measure clean and repeat installs separately before revising them.

## Verification

From the repository root run these commands.

```sh
bash -n Install.command
bash -n service.sh
python3 tests/test_services.py
```

On an Apple Silicon Mac run these additional checks.

```sh
plutil -lint Info.plist
bash Install.command --verify-build
```

The second command builds, signs and checks a temporary app, compares the bundled service helper and removes the temporary directory. It neither launches the dashboard nor installs packages. The workflow in .github/workflows/mac.yml requests these checks on push, pull request or manual dispatch.

## Progress and next checks

December 23, 2026. The Linux development run passed shell syntax and 14 isolated tests. These use substitute tools for macOS, Homebrew and uv. No native build was established. The GitHub connector reported no workflow runs for 6b5e9d5. The cause is unknown.

1. Review the latest GitHub Actions result. If absent, inspect Actions permissions and runner availability before drawing conclusions. Keep paid usage disabled unless authorized.
2. Verify the native bundle and launch it on a clean account. Check missing Homebrew, existing uv, occupied ports, cancellation, first login and the low storage warning.
3. Confirm a test chat survives restart, external processes survive quit and a damaged test environment displays repair directions. Use disposable data.
4. Before distribution evaluate signing, notarization, dependency licenses, backup and recovery. No release has been published.

## Test builds

The macOS workflow on main requests a seven-day OllaPilot-macOS-arm64 artifact after the signed bundle passes verification. Extract the artifact and its inner ZIP to preserve the app bundle. This is an ad hoc signed development build without Apple notarization. Check the Actions result for the exact commit before using it. No release is created.
