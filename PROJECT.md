# Engineering handoff

## Current state

OllaPilot 0.7.0 has Lite and Full development builds. The dashboard installs, starts and stops managed services, checks versions, opens local endpoints and reads logs. Installation includes dependency checks, storage allowances and a confirmation sheet. Updates are informational. No automatic upgrades or migration.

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
python3 -m unittest discover -s tests
```

On an Apple Silicon Mac run these additional checks.

```sh
plutil -lint Info.plist
bash Install.command --verify-build
```

The second command builds, signs and checks a temporary app, compares the bundled service helper and removes the temporary directory. It neither launches the dashboard nor installs packages. The workflow in .github/workflows/mac.yml requests these checks on push, pull request or manual dispatch.

## Progress and next checks

December 24, 2026. GitHub's Actions page confirmed native build 6 succeeded even though the connector showed no runs. Check the Actions page directly when results disagree. The user reported the earlier build appeared to work.

Version 0.2 adds a combined preflight, sequential installation, managed startup with API readiness checks, adaptive dashboard controls and a verified disk image workflow. The setup log is separate from each service log. Reuse compatible existing services. Never remove completed installs on partial failure. Allow retries after user fixes. The Install Homebrew button downloads the official Apple Silicon package. Check the GitHub release digest and macOS package trust before requesting administrator privileges. Verify the staged copy again before using the system installer. Existing broken brew executables require manual repair. Authorization and clean installation need a live Mac test.

Local validation passed 19 isolated tests plus both shell syntax checks. Confirm native build results on the commit's Actions page. Test the disk image in Finder, light and dark appearances, missing Homebrew, interrupted installs, occupied ports, first admin login, external service survival, quit and chat persistence on a disposable Mac account before release.

## Test builds

The workflow retains separate OllaPilot-Lite-macOS-arm64 and OllaPilot-Full-macOS-arm64 artifacts for seven days on main. Unzip it once and open the DMG. For local packaging set OLLAPILOT_BUILD_DMG to a new absolute .dmg path when running the verification command. Ad hoc signing does not provide Apple notarization.

## Distribution decision, December 24

Keep development free. Provide a local source build and an ad hoc signed test image. Do not disable Gatekeeper or automate security exceptions. The Homebrew installation authorization is separate from first-launch trust. If public distribution is funded later, use a Developer ID Application certificate, hardened runtime, timestamped signatures and Apple notarization. Staple and validate the ticket, then test a fresh download on a clean Mac before publishing. Keep signing keys out of the repository and untrusted builds.

## Runner recovery, December 26

Runs 8 and 9 ended before any build steps ran. GitHub reported hosted runner allocation failures for run 9. Default builds now cross-compile on a standard macOS 15 Intel host. Choose macos-15 in the manual workflow to use Apple Silicon. The installer permits Intel only in verification mode. Swift still targets arm64 and lipo checks the output before signing. A successful cross-build verifies packaging, not execution on an Apple Silicon Mac.

## Version 0.3, December 27

The dashboard's Stop services control appears for one or both running child processes owned by this app, including during API startup. It requests termination of Open WebUI and then Ollama. Busy setup disables it. External services remain untouched. Individual controls remain available. The approved OllaPilot name and bundle identifier remain unchanged. The installer generates a macOS icon set from OllaPilot.png. The dashboard uses the application icon.

On a live Mac, verify the header with neither, either or both services managed, a mixed external and managed pair, external services only, and a second click during shutdown. Check the header at the default window width and confirm the managed processes return to Stopped.

## Version 0.4 · Interface selection

ChatInterfaces.swift holds the eight choices, native desktop lifecycle, selection and local URL validation. The main dashboard routes only fixed client identifiers to the bundled helpers. desktop.sh restricts Homebrew to four casks. Never force quit or claim an existing application. libre.sh manages a dedicated local Compose project with ownership labels. Use the existing backup and logging rules. Third-party clients are downloaded separately. Check upstream terms before redistribution.

Run shell syntax checks on desktop.sh and libre.sh too. Tests simulate Homebrew, macOS verification and Docker. The Mac workflow also runs Swift URL, selection and process tests. Before promoting to a stable release verify first launches, provider configuration, saved choices, stop-all with mixed ownership, Docker to Ollama connectivity and layouts in light and dark mode. Preserve the manual provider step until supported upstream configuration methods are verified.

## Version 0.5 · Learning guides

The dashboard opens both guides without requiring a service. Guides.swift contains the sheets and glossary search. Glossary.swift holds beginner definitions. Models.swift stores the dated snapshot, filters and links. Keep the family pull order, date, selected tag sizes and guide counts synchronized when refreshing the catalog. Check each exact tag against its Ollama listing. Do not treat family-wide capabilities as support in every variant. Separate embedding use from chat. Only explicit links leave the app.

The Swift test harness checks table integrity, term lookup, filters and download units. On a Mac test opening both panels before setup, navigating with the keyboard, searching, scrolling, clipboard feedback, light and dark modes, and local use without connectivity.

## Version 0.6.0 · December 28, 2026

One shared SwiftUI dashboard. Lite is the default. Only Full compiles Full.swift, Health.swift and Manager.swift with FULL. Both editions lock dashboard.lock in the shared Application Support directory for process lifetime to avoid concurrent installs. Older versions do not honor this lock. Full sets OLLAMA_MODELS for its managed server only. No migrations. Model mutations require a running managed process. Keep release checks opt-in and installation manual until authenticated updates are available.

Run the verification command again with OLLAPILOT_EDITION=Full. CI runs both Swift harnesses and checks two arm64 DMGs. Manual main workflow input draft_release prepares a draft with SHA256SUMS. Never publish without testing. Local Linux validation passed 31 isolated tests and four shell syntax checks. Check Actions for native compilation. Live Mac checks pending for both editions, concurrent launch, server ownership, menu shortcuts, disk disconnect, pull cancellation, unload, delete confirmation, diagnostic privacy and offline behavior.

## Version 0.6.1 · Full dashboard

Full keeps the banner and active install progress above the scroll area. Four collapsed sections remember their state in Full preferences. Poll services at dashboard level while collapsed. Lite retains card polling. InstallStage uses one owner-only file in Application Support under the existing process lock. Helpers write a current step, total and short label. No log scraping or elapsed-time estimates. Nested combined installs report only the missing packages. The active step remains indeterminate until the helper advances. Model downloads keep their separate per-layer meter.

Check the Swift stage parser in the Full harness and the helper tests on every build. Verify on a live Mac with a slow connection, cancellation of Homebrew authorization, a failed install, a second run with one component missing, resizing and relaunch with sections closed.

## 0.6.2 · Cancel Installation in both editions

InstallControl.swift runs one package helper at a time. It creates a private temporary directory per invocation. The cancel marker is a request. Exit 130 plus an outstanding request acknowledges it. A completed standalone package remains a success, while cancellation during combined installation suppresses subsequent automatic startup. Wait for helper exit before clearing busy state and removing the directory. Keep launch, stop and model operations independent.

Bundle cancel.sh alongside all helpers. Only terminate a directly owned download child. Protect Homebrew, macOS authorization, uv, environment creation, writes and verification. Never uninstall completed packages, purge shared caches or delete chat data on cancel. Run the shell checks including cancel.sh, Python suite and both Swift harnesses. Verify the pinned buttons, protected-step messaging, canceled authorization, partial setup retry and cleanup on a live Mac before public release.

## 0.7.0 · Mac engines and default browser

Keep the build hold in AGENTS.md. Engines.swift stores the selection and local file paths per preference domain. engines.sh accepts only omlx, llama and mlx. Loopback ports are 8011, 8012 and 8013 respectively. Probe /v1/models but never adopt an unknown listener. Studio.swift checks the LM Studio CLI on port 1234 and verifies socket ownership before requesting server stop. If ownership cannot be established, stop from LM Studio. Do not stop its desktop app or daemon. Check upstream CLI output on a real Mac before release.

The Open WebUI helper accepts a fixed backend ID. The default keeps the original data directory. Alternate profiles use profiles/<id> with a local OpenAI-compatible endpoint. Test first-run admin setup, model listing, provider authentication, chat history isolation and restoring Ollama. Verify oMLX tap installation and MLX LM compatibility on current hardware. Check query-free custom website detection and launching a non-Safari default browser. Portal readiness is independent of inference.

Non-build validation covers shell syntax and 46 simulated tests excluding installer build checks. Run Swift checks and both packages only when directed.

The shared dashboard footer reads the bundled version and build number. The packaging step passes github.run_number to both editions and verifies CFBundleVersion before signing. Local builds use Info.plist unless OLLAPILOT_BUILD_NUMBER is set. Check both footers against the next authorized run while scrolling.

## 0.7.0 · Restart

Use the managed process identity, wait for termination and recheck availability before launch. Desktop apps get a normal quit request with a 30-second limit. Only restart the LibreChat API container and leave MongoDB running. LM Studio restart requires a confirmed stop. Live checks needed for active generations, save prompts, profile retention, disconnected model volumes, port conflicts and an external replacement process. All 51 local simulated tests and shell syntax checks passed. The user requested the 0.7.0 build. Resume the build hold afterward.

[Build 18](https://github.com/ResonantEcho/OllaPilot/actions/runs/52417747974) passed for 047e4bd. The macOS runner completed the helper checks, Swift harnesses, arm64 compilation, DMG verification and both artifact uploads. This verifies packaging and simulated tests only. The build hold is active again.
