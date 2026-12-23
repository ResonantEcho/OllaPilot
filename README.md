# OllaPilot 0.1

Source preview for Apple Silicon Macs running macOS 14 or newer. The SwiftUI dashboard uses a small Bash helper. No Docker, Rust toolchain or web server is needed for the dashboard. Inspired by https://github.com/andrewpayne68/ollama-openwebui-macos26. Independently implemented.

## Install

1. Extract the ZIP. Review Install.command and service.sh. In Terminal type `cd `, drag the extracted project folder into the window and press Return.
2. Run `bash Install.command`. If prompted to install Apple's command line tools, finish that installation and repeat the command. This builds an ad hoc signed app in ~/Applications and opens it. The distribution is source only and has no Apple notarization.
3. For new service installations, install native Homebrew from https://brew.sh if missing and reopen OllaPilot.
4. Click Install under Ollama, then Start. Wait for Online. Install Open WebUI, start it and wait for its API. First launch can require downloads. Show log opens the per-service file. Open WebUI opens your browser. Create the initial administrator account immediately, then download a model from the admin model settings.

## Upgrading from LocalDeck

Quit the previous app before opening OllaPilot. If only `~/Library/Application Support/LocalDeck` exists, OllaPilot continues using that folder for the Python environment, data and logs. Substitute that path in the backup and upgrade instructions below. Moving the environment can break embedded paths. If both folders exist, OllaPilot uses its own folder and leaves the old one untouched. No data is merged or deleted.

## Behavior and limits

* Ollama is the Homebrew formula, using standard ~/.ollama storage. An existing formula can be started from here. The standalone Ollama.app is detected at standard installation locations and blocks a duplicate install. Quit externally running services at their original launcher. No automatic conversion of pipx, Docker, or desktop apps.
* WebUI uses uv with Python 3.12 in ~/Library/Application Support/OllaPilot/env. Its data lives in the sibling data folder. This creates a new account database. Existing external chats are not migrated. Keep backups of the entire OllaPilot support folder including hidden files. Logs append there and may contain private information.
* Managed services bind to loopback. The dashboard polls /api/version every four seconds on ports 11434 and 8080. A compatible response on either port can look like an external service. An occupied port blocks startup. If startup stalls, check the log. Stop sends SIGTERM to the launched process only. Quit requests both stops without waiting for shutdown. Models and chats remain on disk.
* Update checks contact Homebrew and PyPI on demand. Numeric comparison covers ordinary stable releases and ignores Homebrew revision suffixes. External installations can use different release channels. No upgrade is applied. To upgrade manually, stop the service and back up data first. Run `brew upgrade ollama` or `uv pip install --python "$HOME/Library/Application Support/OllaPilot/env/bin/python" --upgrade open-webui` and recheck.
* To remove only the dashboard, quit it and move ~/Applications/OllaPilot.app to Trash. Packages, logs and user data remain.

## Verification

Run `python3 tests/test_services.py` for isolated command tests. The included GitHub Actions workflow compiles Swift on macOS when pushed. It does not install packages. Before release test a clean Mac, a busy port, first login, model listing, stop and restart with retained chat history, external process survival, offline checks and quit. Native compilation and live service tests are pending.
