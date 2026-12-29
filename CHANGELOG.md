# OllaPilot changes

## Unreleased

## 0.7.0

[Build 18](https://github.com/ResonantEcho/OllaPilot/actions/runs/52417747974) passed both Swift harnesses and packaged both Apple Silicon disk images. Live Mac testing remains pending.

### Lite and Full

* Show the version and build number in the bottom-right corner of both dashboards. GitHub packages use the macOS workflow run number. Local builds default to the source Info.plist value.
* Replace portal addresses with **Launch Web Portal** in the default browser for Open WebUI, LibreChat and responding custom local sites. Reveal saved addresses only for editing. Keep API controls separate and hide them while offline.
* Choose Ollama, LM Studio, oMLX, llama.cpp or MLX LM. Retain the selected engine across launches. Stop managed services before switching.
* Add local model selection, installation checks, cancellation and server controls for the three command-line engines. LM Studio uses its official download and installed CLI.
* Give each alternate engine a separate managed Open WebUI profile. Desktop providers require manual configuration. LibreChat and Full’s built-in model manager remain Ollama-specific.
* Restart running managed engines and chat apps independently. Preserve the selected model path and WebUI profile. LibreChat restarts only the verified API container.

## 0.6.2

Both editions support safe installation cancellation. [Verified build 17](https://github.com/ResonantEcho/OllaPilot/actions/runs/52396699307).
