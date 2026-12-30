# ime-select

**English** | [简体中文](README.md)

[![Build](https://github.com/imroc/ime-select/actions/workflows/build.yml/badge.svg)](https://github.com/imroc/ime-select/actions/workflows/build.yml)
[![Release](https://github.com/imroc/ime-select/actions/workflows/release.yml/badge.svg)](https://github.com/imroc/ime-select/actions/workflows/release.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

`ime-select` is a tiny, dependency-free macOS command-line tool for switching input sources (~200 lines of Swift in a single file).

It switches input sources by asking the **currently focused app itself** to do so over **TSM (Text Services Manager — macOS's framework for communication between apps and input methods)**. This is equivalent to clicking the input source in the menu bar: the previous input method receives proper deactivation notifications and finishes composition cleanly (for example, WeType closes its candidate window immediately and commits the raw typed letters instead of leaving an orphan candidate popup on screen). It **never pops up helper windows, never steals focus, and never relies on a background daemon**.

## Why not macism or im-select?

| | `ime-select` (this repo) | `macism` 4 | `im-select` (`daipeihust`) |
| --- | --- | --- | --- |
| Switching mechanism | **TSM message 7 for all sources (including ABC)**; TIS fallback only on timeout | CJKV via TSM (proxied to `macism --serve`); ABC / non-CJKV via background `TISSelectInputSource` | `TISSelectInputSource` |
| Switching back to ABC on macOS 26/27 | Reliable (focused app performs the switch) | Occasional race where menu bar shows ABC but focused app still types Chinese | Same race (depends on TIS backend) |
| Behavior on TSM timeout | Silently falls back to `TISSelectInputSource` (no UI) | Pops a tiny `TemporaryWindow` and force-activates it (~150 ms focus steal) | No popup, but CJK switching is unreliable |
| Process model | One-shot CLI process, exits when done | Client + long-running `macism --serve` daemon | One-shot process |
| Dependencies | None (`swiftc` from Xcode CLT is enough) | Homebrew | Homebrew / binary download |

Note: This project (`ime-select`, with an `e`) is unrelated to [`daipeihust/im-select`](https://github.com/daipeihust/im-select) (`im-select`, without the `e`).

## How It Works (and Private Symbol Transparency)

1. Resolves `CPSGetKeyFocusProcess` and `GetProcessPID` at runtime via `dlsym` to find the PID that currently owns keyboard focus (initializes `NSApplication.shared` and retries once if needed).
2. Resolves `_CreateFlattenedInputSource` via `dlsym` to serialize the target `TISInputSource` into a dictionary under `tsmInputSourceSelectedInpSrcKey` (XML property list).
3. Connects to the focused process's TSM message port `com.apple.tsm.portname` via `CFMessagePortCreatePerProcessRemote` and sends message ID `7` synchronously (0.3s timeout).
4. Retries once after 50ms if the first request fails or times out; only then falls back to the public `TISSelectInputSource` API and reports `tis-fallback`.

Private symbols are looked up dynamically at runtime rather than linked against, so building requires only standard macOS frameworks. If a future macOS release removes them, `dlsym` returns `nil` and the tool safely degrades to `TISSelectInputSource` instead of crashing. **No Accessibility permission and no root privileges are required** to switch input sources.

## Installation

### Option 1: Prebuilt binaries from Releases (fastest)

Download from [Releases](https://github.com/imroc/ime-select/releases) (every release includes a binary download table with SHA-256 hashes):

| Archive suffix | Target | Notes |
| --- | --- | --- |
| `macos-universal.tar.gz` | **All Macs (recommended)** | Fat binary with both `arm64` and `x86_64` |
| `macos-arm64.tar.gz` | Apple Silicon (M1/M2/M3/M4, etc.) | Smallest size |
| `macos-x86_64.tar.gz` | Intel Macs | x86_64 only |

Example with universal (`TAG` is the release tag):

```sh
TAG=v1.0.0
curl -LO "https://github.com/imroc/ime-select/releases/download/${TAG}/ime-select-${TAG#v}-macos-universal.tar.gz"
curl -LO "https://github.com/imroc/ime-select/releases/download/${TAG}/SHA256SUMS"
shasum -a 256 -c SHA256SUMS

tar -xzf "ime-select-${TAG#v}-macos-universal.tar.gz"
sudo install -m 755 ime-select /usr/local/bin/ime-select
sudo install -m 755 ime-select-nvim /usr/local/bin/ime-select-nvim
# Or user-local (no sudo, ensure ~/.local/bin is in PATH):
# mkdir -p ~/.local/bin && install -m 755 ime-select ime-select-nvim ~/.local/bin/
```

**Gatekeeper / quarantine notice**: Release binaries are ad-hoc signed (no paid Apple Developer ID / notarization) and downloaded over the network, so macOS marks them with `com.apple.quarantine`. If Gatekeeper blocks the first run, either remove quarantine on that specific binary:

```sh
sudo xattr -dr com.apple.quarantine /usr/local/bin/ime-select
```

or allow it in **System Settings → Privacy & Security → Open Anyway**. Running the tool itself does **not** require `sudo` (and `sudo` cannot switch the GUI user's focused app over TSM) — install to a user-writable directory or run without sudo once installed.

### Option 2: Build from source (no quarantine attribute)

Requires macOS 10.15+ (tested on macOS 26/27) and Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/imroc/ime-select.git
cd ime-select

make                  # builds native binary at build/ime-select
make test             # read-only smoke tests (never switches your IME)
sudo make install     # installs to /usr/local/bin (both ime-select and ime-select-nvim)
# No sudo? Use a custom prefix:
# make install PREFIX="$HOME/.local"
```

Uninstall with `sudo make uninstall` (pass the same `PREFIX` if you customized it).

Cross-compilation note: native `make build` works with Command Line Tools alone. Building all three architectures via `make dist` locally on an Apple Silicon Mac requires full **Xcode** (select it with `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`) because the minimal CLT ships arm64-only Swift compatibility libraries. Or simply push a `v*` tag and let GitHub Actions (`macos-latest`, full Xcode preinstalled) build and publish all architectures for you.

## Usage

```text
ime-select                     # Switch to default ASCII layout ABC (com.apple.keylayout.ABC)
ime-select <input-source-id>   # Switch to a specific input source ID
ime-select --check             # Read-only: prints "ime-select <version> current=<input-source-id>"
ime-select --list              # Read-only: lists enabled input source IDs (* marks the current one)
ime-select -V | --version      # Prints "ime-select <version>"
ime-select -h | --help         # Prints help (in Chinese)
```

Find your input method IDs with `ime-select --list` (e.g., `com.apple.keylayout.ABC`, `com.tencent.inputmethod.wetype.pinyin` for WeType, `com.sogou.inputmethod.sogou.pinyin` for Sogou):

```text
$ ime-select --list
  com.apple.keylayout.ABC  (ABC)
* com.tencent.inputmethod.wetype.pinyin  (WeType)
```

### Switch Output and Exit Codes

| Output / case | Exit code | Meaning |
| --- | --- | --- |
| `already-target` | `0` | Already on the target input source; returns immediately without sending a switch request |
| `tsm <ms>ms` | `0` | Switched via TSM (e.g. `tsm 45.2ms`) |
| `tis-fallback <ms>ms` | `0` | Both TSM attempts timed out/failed; fell back to `TISSelectInputSource` |
| Error message on stderr (unknown source ID or bad arguments) | `2` | Invalid arguments or input source not found |

## Integrations

### 1. Neovim (zero plugins, 20-line autocmd, never loses memory)

Many auto-switch plugins overwrite the saved input source on `CmdlineLeave`, so running `:w` in normal mode saves ABC as your "previous input method" and `InsertEnter` never restores Chinese. This self-contained snippet remembers **only non-ABC sources**, keeps state per Neovim instance, and switches asynchronously:

```lua
local IME = "/usr/local/bin/ime-select" -- change if installed in ~/.local/bin
local default_im = "com.apple.keylayout.ABC"
local saved_im = "com.tencent.inputmethod.wetype.pinyin" -- your preferred non-ASCII IME

local function current_im()
  local out = vim.fn.system({ IME, "--check" })
  return vim.trim(out):match("current=(%S+)") or default_im
end

local function switch_to(id)
  if not id or id == "" or id == current_im() then return end
  if vim.system then
    vim.system({ IME, id }, { detach = true })
  else
    vim.fn.jobstart({ IME, id }, { detach = true })
  end
end

vim.api.nvim_create_augroup("ime-select-auto", { clear = true })
vim.api.nvim_create_autocmd("InsertLeave", {
  group = "ime-select-auto",
  callback = function()
    local cur = current_im()
    if cur ~= default_im then saved_im = cur end
    switch_to(default_im)
  end,
})
vim.api.nvim_create_autocmd("InsertEnter", {
  group = "ime-select-auto",
  callback = function() switch_to(saved_im) end,
})
```

### 2. Neovim with `keaising/im-select.nvim`

`im-select.nvim` invokes `<default_command>` with **no extra arguments to query the current IME** and `<default_command> <id>` to switch. Because `ime-select` with no arguments switches to ABC by design, point `default_command` at the bundled wrapper script `ime-select-nvim` (installed by `make install` and included in release archives):

```lua
require("im_select").setup({
  default_command = "/usr/local/bin/ime-select-nvim",
  default_im_select = "com.apple.keylayout.ABC",
  -- Drop the default CmdlineLeave: otherwise running :w overwrites saved state with ABC
  set_default_events = { "InsertLeave" },
  set_previous_events = { "InsertEnter" },
  async_switch_im = true,
})
```

### 3. Karabiner-Elements: Toggle ABC <-> WeType with Ctrl+Space

Add this `manipulators` entry to `profiles[].complex_modifications.rules` in `~/.config/karabiner/karabiner.json` (adjust `shell_command` paths to your installation path; Karabiner reloads within ~1 second):

```json
{
  "description": "Ctrl+Space: non-ABC -> ABC; ABC -> WeType (TSM, no focus steal)",
  "manipulators": [
    {
      "type": "basic",
      "from": {
        "key_code": "spacebar",
        "modifiers": { "mandatory": ["control"], "optional": ["any"] }
      },
      "conditions": [
        {
          "type": "input_source_unless",
          "input_sources": [{ "input_source_id": "^com\\.apple\\.keylayout\\.ABC$" }]
        }
      ],
      "to": [{ "shell_command": "/usr/local/bin/ime-select com.apple.keylayout.ABC" }]
    },
    {
      "type": "basic",
      "from": {
        "key_code": "spacebar",
        "modifiers": { "mandatory": ["control"], "optional": ["any"] }
      },
      "conditions": [
        {
          "type": "input_source_if",
          "input_sources": [{ "input_source_id": "^com\\.apple\\.keylayout\\.ABC$" }]
        }
      ],
      "to": [{ "shell_command": "/usr/local/bin/ime-select com.tencent.inputmethod.wetype.pinyin" }]
    }
  ]
}
```

Tip: In **System Settings → Keyboard → Input Sources**, turn off "Automatically switch to a document's input source" if it fights your manual switching.

## Makefile Targets & Releasing

Run `make help` to list all targets:

| Command | Description |
| --- | --- |
| `make` / `make build` | Build native binary to `build/ime-select` (`make build ARCH=arm64` to cross-build) |
| `make test` | Read-only smoke tests (`--help`, `--version`, `--check`, `--list`, exit codes); **never switches IME** |
| `make install` | Install into `$(PREFIX)/bin` (default `/usr/local`; `PREFIX=$HOME/.local` avoids sudo; `DESTDIR` supported) |
| `make uninstall` | Remove `ime-select` and `ime-select-nvim` from `$(DESTDIR)$(PREFIX)/bin` |
| `make dist` | Build `arm64` and `x86_64` separately, create a `universal` fat binary with `lipo`, package 3 `.tar.gz` archives and write `SHA256SUMS` |
| `make release-notes` | Generate bilingual release notes with a binary download table into `dist/release-notes.md` from `SHA256SUMS` |
| `make release` | Produce all local release artifacts (archives + checksums + notes) without network access |
| `make publish` | Publish to GitHub Releases via `gh release create` (refuses to overwrite an existing release unless `FORCE=1`) |
| `make clean` | Remove `build/` and `dist/` |

### Cutting a Release

**Option A: Push a tag and let GitHub Actions do everything (recommended)**

```sh
git tag -a v1.0.1 -m "ime-select v1.0.1"
git push origin main
git push origin v1.0.1
```

Pushing any `v*` tag triggers `.github/workflows/release.yml` on `macos-latest`: read-only smoke tests → multi-arch builds → bilingual release notes with binary download links → GitHub Release creation with all archives and `SHA256SUMS` attached. You can also re-run or backfill an existing tag via **Actions → Release → Run workflow** (`workflow_dispatch`).

**Option B: Build and publish from your Mac (requires `gh` and `gh auth login`)**

```sh
git tag -a v1.0.1 -m "ime-select v1.0.1"
git push origin main v1.0.1

make release          # local-only artifacts and download list in dist/
make publish          # create GitHub release (or pass FORCE=1 to overwrite an existing one)
```

`.github/workflows/build.yml` also runs `make test` on every push to `main` and every PR.

## Credits & License

- The TSM message-7 approach is adapted from `TSMUtils.selectInFocusedApp` in [laishulu/macism](https://github.com/laishulu/macism) (MIT License); the original technique was discussed in [rime/squirrel#866](https://github.com/rime/squirrel/pull/866).
- Thanks to [keaising/im-select.nvim](https://github.com/keaising/im-select.nvim) for mode-based auto-switching ideas.

Licensed under the **MIT License** — see [LICENSE](LICENSE) (includes laishulu's MIT copyright notice).
