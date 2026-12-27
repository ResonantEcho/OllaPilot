# OllaPilot 0.3

<img src="OllaPilot.png" width="112" alt="OllaPilot icon">

**Stop services** appears in the header while this app manages a running process. It requests shutdown of Open WebUI first, then Ollama. Externally launched services keep running. You can still stop either service individually.

Source preview for Apple Silicon Macs running macOS 14 or newer. The SwiftUI dashboard uses a small Bash helper. No Docker, Rust toolchain or web server is needed for the dashboard. Inspired by https://github.com/andrewpayne68/ollama-openwebui-macos26. Independently implemented.

## Install the test build

Open [macOS builds](https://github.com/ResonantEcho/OllaPilot/actions/workflows/mac.yml) while signed in and choose a successful main build from version 0.3 onward. Download the OllaPilot-macOS-arm64 artifact. Extract the ZIP, open the DMG, and drag OllaPilot into Applications. Quit any older instance first. The app is ad hoc signed and has no Apple notarization.

Choose **Set up both** to review dependencies and available storage. **Install and start** checks both services before changing packages, installs only missing components, waits for Ollama, then starts Open WebUI. If needed, choose **Install Homebrew**. OllaPilot downloads the official package in the background and rechecks dependencies. macOS handles administrator approval. The dashboard also supports individual installs. No models are downloaded by OllaPilot.

If a step fails, open **Setup log** or the service log and address the reported issue. Retry setup to keep completed installations. Startup checks wait up to about a minute for Ollama and five minutes for WebUI. A timeout does not kill the process. When both APIs respond, use **Open chat**. On a new WebUI installation create your first administrator account promptly.

## Build locally for personal testing

A downloaded OllaPilot test build may require individual approval in Privacy & Security. Apple checks downloaded applications for a Developer ID signature and notarization. This project currently uses ad hoc signing. A DMG alone does not change that.

To avoid relying on a downloaded executable, use the source build below. It creates a new app on your Mac using Apple's free Command Line Tools. Quit the old app first. If you already have a copy in ~/Applications, move that app aside for rollback. Leave the OllaPilot Application Support directory intact. Open the newly built app from ~/Applications to avoid launching another copy. System or organization policies can still apply.

Leave Gatekeeper enabled. Verify the source before installing. If macOS warns about malware or a damaged app, stop and investigate. See [Apple's app safety guidance](https://support.apple.com/en-us/102445).

### Source build steps

1. Extract the ZIP. Review Install.command and service.sh. In Terminal type `cd `, drag the extracted project folder into the window and press Return.
2. Run `bash Install.command --check` for a report without building. Run `bash Install.command` to repeat the checks, build the locally signed dashboard in ~/Applications and open it. If Apple Command Line Tools are missing, run `xcode-select --install`, finish setup and retry. This source preview is not notarized.
3. Select **Install** beside a service to review its requirements, storage budget and available home volume space. Use **Install Homebrew** if prompted. Open WebUI can use an existing uv without Homebrew. Confirm installation only after reviewing the plan.
4. Install Ollama, then click Start. Wait for Online. Install Open WebUI, start it and wait for its API. First launch can require downloads. Show log opens the per-service file. Open WebUI opens your browser. Create the initial administrator account immediately, then download a model from the admin model settings.

## Storage estimates

Allow roughly 2 GB for the Ollama server and 10 GB for Open WebUI with Python and dependencies. These are planning allowances, not measured package sizes or minimum requirements. Versions, shared packages, caches and temporary files affect usage. Budget separately for Apple developer tools, Homebrew itself, models and user data. Low space triggers a warning. Missing requirements block installation until resolved.

## Behavior and limits

* Ollama is the Homebrew formula, using standard ~/.ollama storage. An existing formula can be started from here. The standalone Ollama.app is detected at standard installation locations and blocks a duplicate install. Quit externally running services at their original launcher. No automatic conversion of pipx, Docker, or desktop apps.
* WebUI uses uv with Python 3.12 in ~/Library/Application Support/OllaPilot/env. Its data lives in the sibling data folder. This creates a new account database. Existing external chats are not migrated. Keep backups of the entire OllaPilot support folder including hidden files. Logs append there and may contain private information.
* Managed services bind to loopback. The dashboard polls /api/version every four seconds on ports 11434 and 8080. A compatible response on either port can look like an external service. An occupied port blocks startup. If startup stalls, check the log. Stop sends SIGTERM to the launched process only. Quit requests both stops without waiting for shutdown. Models and chats remain on disk.
* Update checks contact Homebrew and PyPI on demand. Numeric comparison covers ordinary stable releases and ignores Homebrew revision suffixes. External installations can use different release channels. No upgrade is applied. To upgrade manually, stop the service and back up data first. Run `brew upgrade ollama` or `uv pip install --python "$HOME/Library/Application Support/OllaPilot/env/bin/python" --upgrade open-webui` and recheck.
* To remove only the dashboard, quit it and move ~/Applications/OllaPilot.app to Trash. Packages, logs and user data remain.

## Verification

Run `python3 tests/test_services.py` for isolated command tests. The GitHub Actions workflow requests a signed bundle check on macOS. Run `bash Install.command --verify-build` on an Apple Silicon Mac to verify without installing. See [PROJECT.md](PROJECT.md) for the engineering handoff. It does not install packages. Before release test a clean Mac, a busy port, first login, model listing, stop and restart with retained chat history, external process survival, offline checks and quit. Check the latest workflow for native compilation. Live service testing is separate.
