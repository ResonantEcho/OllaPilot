# OllaPilot 0.7.0 · Lite and Full

<img src="OllaPilot.png" width="112" alt="OllaPilot icon">

## Choose an AI engine

Use **Restart** next to Stop to relaunch a running engine, Open WebUI or a managed chat app. Active requests can be interrupted. Restarting LibreChat affects its API container only. Resolve any save prompt in the desktop app. If it declines to quit or takes too long, OllaPilot skips the relaunch. External apps and custom URLs remain under their original owner’s control.

Choose **AI engine** in Lite or Full. Stop managed services before switching. Your selection is saved on this Mac. No model files are converted or moved.

| Engine | Setup | Model selection |
| --- | --- | --- |
| Ollama (default) | Existing Homebrew flow | Ollama library, including Full’s built-in manager |
| [LM Studio](https://lmstudio.ai/download) | Download from the publisher, open once and enable the CLI | Load a model in LM Studio. The server uses port 1234 |
| [oMLX](https://github.com/jundot/omlx) | Publisher’s Homebrew tap, macOS 15 or later | Select a folder of MLX models |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | Homebrew formula | Select a local GGUF file |
| [MLX LM](https://github.com/ml-explore/mlx-lm) | Isolated Python environment with uv | Select one MLX model folder with config.json and weights |

Use trusted model sources. Local services share access with other programs on your Mac. Managed Open WebUI starts a separate profile for each alternate engine. Create the first administrator account for each new profile. Switching back restores the previous profile. External portals and desktop clients retain their own settings. Configure compatible desktop clients manually with the engine API. LibreChat requires Ollama. The advanced model manager and diagnostics currently target Ollama.

Choose **Launch Web Portal** once the portal responds. It opens in the default browser. A custom local address is shown only when entering or editing it. While selected, OllaPilot sends local HTTP HEAD checks without following redirects. A response indicates reachability only. A model still needs to be loaded.

## Choose an edition

| Feature | Lite | Full |
| --- | --- | --- |
| Service setup, chat selection, guides, status, logs and version checks | Yes | Yes |
| Guided setup, menu bar shortcuts and release notifications | | Yes |
| Model downloads, unloading, deletion and test prompts | | Yes |
| External model folder, resource readings and diagnostics | | Yes |

In Full, expand **AI engine**, **Chat**, **Models & tools** or **Learn & setup** as needed. OllaPilot remembers which sections you leave open. During installation, the current step and elapsed time stay visible. Filled segments mark completed steps. The moving segment represents the current step. Steps can take different amounts of time.

**Cancel Installation** is available in both editions during setup and in the Homebrew sheet. OllaPilot can stop its own Homebrew installer download and LibreChat image pulls. Package managers handle their own downloads and writes together. A request during those steps waits until the next safe boundary. The final package may finish. Keep OllaPilot open until it reports the result. Retry from the dashboard to recheck dependencies and reuse completed work. Cached downloads can remain.

Both are free development builds. Quit one before starting the other. Both use the same local services and Open WebUI data. Lite retains the original preference domain. Full has independent preferences. Quit older copies before upgrading. Closing the dashboard quits the app.

In Full, expand **Learn & setup** for **Guided setup**. Once Ollama is running, expand **Models & tools** and open **Models**, choose a use, check the tag and license, then choose **Install**. Keep the sheet open. Canceling may leave partial files. Choose **Test** for a sample greeting and generation speed. Select the model inside your chat client. External servers are read-only in the manager. Unload releases memory. Delete removes the model for every client of that server.

Memory guidance compares estimated download size with half of installed RAM. Context, other applications and the actual variant affect performance. The space check allows an extra GB. With Ollama stopped, **Storage & updates** can select a dedicated folder on a connected SSD. No files move. Reconnect that drive before starting or restore the default folder. Lite uses the default library. Optional launch checks contact GitHub at most daily. Updates require manual installation.

**Diagnose & repair** shows system and service readings, identifies possible port conflicts and offers startup or recovery steps. Review the diagnostic summary before sharing it. The paper plane menu opens common controls while the app is running.

## Learn about local AI

Choose **What is AI?** to follow a question from the chat app to Ollama and back. **Key terms** explains 25 concepts with examples. **Popular local models** compares 16 families by task, strengths, limitations and sample use. Search by name, filter by task or sort by download size. Copy a tag for a model picker or visit its official listing. These controls do not download or run models.

Both guides work offline, even before setup. External links need a connection. The December 27, 2026 snapshot uses [Ollama library](https://ollama.com/library) family pull counts and one selected local tag per family. Pull counts are not unique users or quality ratings. Sizes and availability can change. The suggested uses are editorial guidance, not benchmarks. Check the exact tag's license and hardware needs before use.

## Choose a chat interface

Select a tile below the Ollama server. The selection persists on this Mac. Switching tiles leaves other clients running. Use **Install** to review prerequisites and approve a background install. Select **Start** to open an installed client. If Ollama is installed but offline, starting a desktop client or LibreChat starts Ollama first.

| Choice | How it runs | First use |
| --- | --- | --- |
| Open WebUI | Private Python environment, browser | Set up both, then create the first administrator account |
| AnythingLLM | Mac app via Homebrew | Choose Ollama as the workspace model provider |
| Chatbox | Mac app via Homebrew | Choose Ollama and a local model |
| Cherry Studio | Mac app via Homebrew | Enable the Ollama provider |
| LobeHub | Mac app via Homebrew | Select Ollama in provider settings |
| LibreChat | Local Docker Compose and MongoDB | Start Docker first, install, start and register at 127.0.0.1:3080 |
| Custom URL | Local browser shortcut | Save an existing HTTP(S) localhost address without credentials or query parameters |
| Engine only | No interface installation | Use the API with your own tools |

The desktop clients use their own onboarding, model selection, data and privacy settings. Use the copy button for the Ollama base URL. OllaPilot does not change provider preferences or share chats. Models are shared when clients use the same Ollama server. Desktop apps can offer external services. Check which provider is active before sending sensitive data.

**Stop services** requests a normal quit from desktop clients launched here, stops managed LibreChat containers and requests termination of Open WebUI and Ollama. Apps can decline a quit request or prompt to save. Existing external apps are detected in the system and user Applications folders. Custom links never grant process control. You can still stop either service individually.

Source preview for Apple Silicon Macs running macOS 14 or newer. The SwiftUI dashboard uses a small Bash helper. The dashboard needs no Docker or Rust toolchain. Docker is optional for LibreChat. Inspired by https://github.com/andrewpayne68/ollama-openwebui-macos26. Independently implemented.

## Install the test build

Open [macOS builds](https://github.com/ResonantEcho/OllaPilot/actions/workflows/mac.yml) while signed in and choose a successful main build from version 0.6 onward. Download either OllaPilot-Lite-macOS-arm64 or OllaPilot-Full-macOS-arm64. Extract the ZIP, open the DMG, and drag OllaPilot into Applications. Quit any older instance first. The app is ad hoc signed and has no Apple notarization.

Choose **Set up both** to review dependencies and available storage. **Install and start** checks both services before changing packages, installs only missing components, waits for Ollama, then starts Open WebUI. If needed, choose **Install Homebrew**. OllaPilot downloads the official package in the background and rechecks dependencies. macOS handles administrator approval. The dashboard also supports individual installs. Setup itself leaves model selection to you.

If a step fails, open **Setup log** or the service log and address the reported issue. Retry setup to keep completed installations. Startup checks wait up to about a minute for Ollama and five minutes for WebUI. A timeout does not kill the process. When both APIs respond, use **Launch Web Portal**. On a new WebUI installation create your first administrator account promptly.

## Build locally for personal testing

A downloaded OllaPilot test build may require individual approval in Privacy & Security. Apple checks downloaded applications for a Developer ID signature and notarization. This project currently uses ad hoc signing. A DMG alone does not change that.

To avoid relying on a downloaded executable, use the source build below. It creates a new app on your Mac using Apple's free Command Line Tools. Quit the old app first. If you already have a copy in ~/Applications, move that app aside for rollback. Leave the OllaPilot Application Support directory intact. Open the newly built app from ~/Applications to avoid launching another copy. System or organization policies can still apply.

Leave Gatekeeper enabled. Verify the source before installing. If macOS warns about malware or a damaged app, stop and investigate. See [Apple's app safety guidance](https://support.apple.com/en-us/102445).

### Source build steps

1. Extract the ZIP. Review Install.command and service.sh. In Terminal type `cd `, drag the extracted project folder into the window and press Return.
2. Run `bash Install.command --check` for a report without building. Run `bash Install.command` for Lite or `OLLAPILOT_EDITION=Full bash Install.command` for Full to repeat the checks, build the locally signed dashboard in ~/Applications and open it. If Apple Command Line Tools are missing, run `xcode-select --install`, finish setup and retry. This source preview is not notarized.
3. Select **Install** beside a service to review its requirements, storage budget and available home volume space. Use **Install Homebrew** if prompted. Open WebUI can use an existing uv without Homebrew. Confirm installation only after reviewing the plan.
4. Install Ollama, then click Start. Wait for Online. Install Open WebUI, start it and wait for its API. First launch can require downloads. Show log opens the per-service file. Open WebUI opens your browser. Create the initial administrator account immediately, then download a model from the admin model settings.

## Optional interfaces

Desktop casks come from Homebrew and remain separate applications. AnythingLLM uses a vendor download without a pinned cask checksum. The helper keeps quarantine enabled and checks Gatekeeper. System approval or first-run setup can still be necessary. Existing installations are never intentionally replaced. Prefer publisher-provided updaters for desktop clients. Allow roughly 2 GB per desktop app or 8 GB for LibreChat as preliminary estimates, excluding Docker, downloaded models and data.

LibreChat support is experimental. Use a running local Docker engine with Compose v2 and a Unix socket. OllaPilot pulls the upstream development image and MongoDB, pins the downloaded digests and uses private credentials and Docker volumes. Its chat-only setup omits search and document ingestion. Docker must reach Ollama at host.docker.internal:11434. A running chat page does not guarantee inference. OllaPilot does not expose Ollama to the LAN or broaden allowed origins. Keep the LibreChat support folder and Docker volumes together when backing up. Stopping does not remove volumes. The latest stable release label may differ from the installed development image.

## Storage estimates

Allow roughly 2 GB for the Ollama server and 10 GB for Open WebUI with Python and dependencies. These are planning allowances, not measured package sizes or minimum requirements. Versions, shared packages, caches and temporary files affect usage. Budget separately for Apple developer tools, Homebrew itself, models and user data. Low space triggers a warning. Missing requirements block installation until resolved.

## Behavior and limits

* Ollama is the Homebrew formula, using standard ~/.ollama storage. An existing formula can be started from here. The standalone Ollama.app is detected at standard installation locations and blocks a duplicate install. Quit externally running services at their original launcher. No automatic conversion of pipx, Docker, or desktop apps.
* WebUI uses uv with Python 3.12 in ~/Library/Application Support/OllaPilot/env. Its data lives in the sibling data folder. This creates a new account database. Existing external chats are not migrated. Keep backups of the entire OllaPilot support folder including hidden files. Logs append there and may contain private information.
* Managed services bind to loopback. The dashboard polls /api/version every four seconds on ports 11434 and 8080. A compatible response on either port can look like an external service. An occupied port blocks startup. If startup stalls, check the log. Stop sends SIGTERM to the launched process only. Quit requests both stops without waiting for shutdown. Models and chats remain on disk.
* Update checks contact Homebrew and PyPI on demand. Numeric comparison covers ordinary stable releases and ignores Homebrew revision suffixes. External installations can use different release channels. No upgrade is applied. To upgrade manually, stop the service and back up data first. Run `brew upgrade ollama` or `uv pip install --python "$HOME/Library/Application Support/OllaPilot/env/bin/python" --upgrade open-webui` and recheck.
* To remove only the dashboard, quit it and move the selected OllaPilot app in ~/Applications to Trash. Packages, logs and user data remain.

## Verification

Run `python3 -m unittest discover -s tests` for isolated command tests. The GitHub Actions workflow requests a signed bundle check on macOS. Run `bash Install.command --verify-build` on an Apple Silicon Mac to verify without installing. See [PROJECT.md](PROJECT.md) for the engineering handoff. It does not install packages. Before release test a clean Mac, a busy port, first login, model listing, stop and restart with retained chat history, external process survival, offline checks and quit. Check the latest workflow for native compilation. Live service testing is separate.
