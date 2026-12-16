# AI Status Bar

A lightweight, dependency-free macOS menu-bar app (plus an optional floating status pill) showing live subscription quota windows across **Claude Code**, **Codex**, and **Antigravity**, alongside optional local/remote OpenAI-compatible backend health checks and worker run counters.

Works across any editor or harness (T3 Code, OpenCode, Claude Code, `agy`, terminal workflows) because it sits in the macOS menu bar and polls the installed CLIs directly.

## Features

- **Live subscription quotas & reset countdowns:**
  - **Claude** (`5h`, `Weekly`, model-scoped `Fable`): queried via `claude` control protocol (without starting a conversation or touching your plan's message flow, and ignoring `ANTHROPIC_API_KEY` overrides).
  - **Codex** (`5h`, `Weekly`): queried via `codex app-server` JSON-RPC (`account/rateLimits/read`), using either ChatGPT Desktop's bundled Codex CLI or `codex` on `PATH`.
  - **Antigravity** (`Gemini Models` and `Claude and GPT models`, `5h` & `Weekly`): queried via `agy usage --json` (requires Antigravity CLI v1.5.22+).
- **Auto-hides missing CLIs:** Only installed providers appear in your menu bar, dropdown, and floating pill.
- **Compact or full menu bar:** Toggle between compact (`C 97·77·63  X 95·81  G 79·94`) and full (`Claude 5h 97% W 77% F 63% | ...`), or hide individual providers.
- **Optional floating status pill:** Borderless, draggable, always-on-top dark pill with color-coded warning/danger thresholds (`<30%` amber, `<15%` red) and manual refresh (`↻`).
- **Optional OpenAI-compatible backend health & worker log:** Configure any number of `/v1/models` endpoints and optionally watch a privacy-safe JSONL worker log (`worker-runs.jsonl`) for live/daily offloading counts.
- **Live OpenCode session activity:** For backends tied to an OpenCode provider, reads OpenCode's session database (`~/.local/share/opencode/opencode.db`, read-only, every 5 s) to show which sessions on that backend are generating and how full their context window is, plus decode speed (`⇢ PC 16% 216t/s`, `ctx 21.2k/131k · 216 tok/s`). Works with any harness that drives `opencode serve`, such as T3 Code or OpenCode Desktop.
- **Automatic update checks:** Once a day (and via **Check for Updates…**) queries the GitHub Releases API for a newer version; when one exists the menu bar shows `↑` and the dropdown offers **Install Update**. Installing downloads the release DMG, verifies it is signed by the same Developer ID team and passes Gatekeeper, replaces the app in place, and relaunches. Source (ad-hoc signed) builds open the release page instead. Turn off with **Automatically Check for Updates**.
- **Launch at Login toggle:** Opt-in via the menu bar dropdown (`~/Library/LaunchAgents/io.github.squeaksquad.ai-status-bar.plist`).

## Requirements

- **macOS 14+** (Sonoma or newer; Apple Silicon or Intel)
- Any subset of:
  - **Claude Code CLI** (`claude` signed in to a Claude subscription)
  - **Codex CLI** (installed via ChatGPT Desktop or `codex` on `PATH`, signed in)
  - **Antigravity CLI** (`agy` v1.5.22+ signed in with Google)
- **Building from source only:** Xcode Command Line Tools (`xcode-select --install`)

## Install & Run

Download **`AIStatusBar-0.1.12.dmg`** from [GitHub Releases](https://github.com/squeaksquad/ai-status-bar/releases/latest), open it, and drag `AIStatusBar.app` to `/Applications`. Releases are Universal binaries (`arm64` + `x86_64`), Developer ID signed, and notarized by Apple.

### Build from source

```sh
git clone https://github.com/squeaksquad/ai-status-bar.git ~/Developer/ai-status-bar
cd ~/Developer/ai-status-bar
./build.sh --launch
```

This builds a release binary, packages `/Applications/AIStatusBar.app` (ad-hoc signed), and launches it in the menu bar.

To run tests or inspect live probe output as JSON from the command line:

```sh
./build.sh --test   # or `swift test` with full Xcode installed
/Applications/AIStatusBar.app/Contents/MacOS/AIStatusBar --probe-once
```

### Releasing (Developer ID + Notarization)

```sh
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
VERSION="0.1.12" \
./scripts/build-release.sh
```

## Optional Configuration (`~/.config/ai-status-bar/config.json`)

With no config file, AI Status Bar runs no backend network probes (only the daily GitHub update check, which can be disabled) and only monitors installed CLI quotas (plus `~/.local/state/ai-status-bar/worker-runs.jsonl` if present).

To monitor local or remote OpenAI-compatible inference servers (Ollama, LM Studio, oMLX, vLLM, etc.), open **Settings…** (⌘,) from the dropdown: the **Backends** tab adds, removes, reorders and tests endpoints, and the **Labels** tab names worker localities. Saving writes `config.json` and refreshes immediately. You can also edit the file by hand. Copy [`config.example.json`](config.example.json) to `~/.config/ai-status-bar/config.json`:

```json
{
  "backends": [
    {
      "id": "local",
      "name": "Local LLM (oMLX / Ollama)",
      "shortName": "Local",
      "url": "http://127.0.0.1:8000/v1/models",
      "timeoutSeconds": 2.0
    },
    {
      "id": "remote",
      "name": "Remote Worker (OpenCode)",
      "shortName": "Remote",
      "opencodeConfig": "~/.config/opencode/opencode.json",
      "opencodeProviderPath": "providers.remote.settings",
      "timeoutSeconds": 2.5,
      "retries": 1
    }
  ],
  "workerLogPath": "~/.local/state/ai-status-bar/worker-runs.jsonl",
  "localityLabels": {
    "local": "local",
    "pc": "PC",
    "cloud": "cloud"
  },
  "compactLocalityLabels": {
    "local": "Mac",
    "pc": "PC"
  }
}
```

Backend entry options:
- Direct HTTP check: set `"url"` (e.g. `http://127.0.0.1:11434/v1/models`) and optionally `"apiKey"` (supports `{env:VAR_NAME}` references).
- OpenCode config pointer: set `"opencodeProviderPath"` (dot-separated key path in `~/.config/opencode/opencode.json`, e.g. `provider.omlx.options` or `providers.myserver.settings`) to read `baseURL` and `apiKey` dynamically without duplicating secrets.

Locality labels:
- Worker-log `locality` values can be anything (`local`, `pc`, `cloud`, or your own, such as `pc2`). Each one is counted separately.
- `localityLabels` names them in the dropdown, floating bar and full menu bar. `compactLocalityLabels` names them in the compact menu bar (defaults: `local` → `Mac`, `pc` → `PC`). With several localities, compact mode shows each count with the label's first letter (`2T·3L`).

Environment overrides:
- `AI_STATUS_BAR_CONFIG`: override the config file path.
- `AI_STATUS_BAR_LOG`: override the `worker-runs.jsonl` path.

## OpenCode Session Activity

A backend's OpenCode provider id comes from the segment after `providers.` in `opencodeProviderPath` (`providers.strata.settings` → `strata`), or set `"opencodeProviderID"` explicitly. Context is the token total of the session's latest completed reply; the limit comes from `limit.context` of that model in the OpenCode config. Decode speed is output + reasoning tokens over streaming time (first token → stream end), token-weighted across the session's last 5 replies, skipping replies under 32 tokens or 0.25 s. A session marked busy with no update for 15 minutes is treated as abandoned.

## Worker Run JSONL Schema (Optional)

Any external wrapper script can emit metadata-only `start` and `end` JSON lines to `~/.local/state/ai-status-bar/worker-runs.jsonl`:

```json
{"ts":1796670000.1,"run_id":"1796670000100-4210","pid":4210,"event":"start","agent":"local-worker","backend":"omlx","locality":"local","mode":"tools"}
{"ts":1796670004.3,"run_id":"1796670000100-4210","pid":4210,"event":"end","agent":"local-worker","backend":"omlx","locality":"local","mode":"tools","duration_s":4.2,"exit_code":0,"outcome":"succeeded"}
```

No prompts, file paths, or command outputs are ever read or required. Unmatched `start` events automatically check PID liveness so crashed runs do not remain stuck as running.

## License

MIT
