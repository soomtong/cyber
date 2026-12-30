[![Latest Build](https://github.com/soomtong/cyber/actions/workflows/latest-build.yml/badge.svg)](https://github.com/soomtong/cyber/actions/workflows/latest-build.yml)
[![Discord Server](https://img.shields.io/discord/828041790711136274.svg?color=7289da&label=Discord&logo=discord&style=flat-square)](https://discord.gg/YF82GYvBxQ)

<img alt="Cyber" src="https://github.com/fubark/cyber/assets/94020660/f7a568bc-5223-41e3-895b-b102d2715187" width="50%">

Cyber is a fast, efficient, and concurrent scripting language. You can embed it in your applications, games, or engines, on the desktop or the web. It also comes with a CLI for scripting on your computer.

- [Homepage](https://cyberscript.dev)
- [Playground](https://cyberscript.dev/play.html)
- [Documentation](https://soomtong.github.io/cyber)
- [Downloads](https://github.com/soomtong/cyber/releases)
- [Performance](https://github.com/soomtong/cyber/blob/master/docs/performance.md)
- [Building](https://github.com/soomtong/cyber/blob/master/docs/build.md)
- [Contributing](https://github.com/soomtong/cyber/blob/master/docs/contributing.md)

### Supported Platforms
- Linux x64 (Ubuntu, Fedora, Arch)
- macOS x64
- macOS arm64
- Windows x64
- WASM WASI (also in the browser through a WASI host, see the playground)

### Install
- Install with Homebrew (macOS, Linux x64)
```sh
brew install soomtong/tap/cyber
```
- Install from the command line (Linux, macOS)
```sh
# Install the most recent release.
curl -fsSL https://raw.githubusercontent.com/soomtong/cyber/master/install.sh | bash

# Install the most recent dev build.
curl -fsSL https://raw.githubusercontent.com/soomtong/cyber/master/install.sh | bash -s latest
```
  The bundle is unpacked into `/usr/local/lib/cyber` and linked as `/usr/local/bin/cyber`.
  Set `CYBER_HOME` and `CYBER_BIN` to use other locations. `sudo` is used only when they are not writable.
- Install on Windows: run `cyber-windows-x64-setup.exe` from [Downloads](https://github.com/soomtong/cyber/releases). It installs `cyber.exe` and the language server `cyber-lsp.exe` into `C:\Program Files\cyberscript` and adds that folder to the system PATH (open a new terminal afterwards). Uninstall it from Windows Settings. The installer is not code signed, so Windows may warn about an unknown publisher.
- Install from [Downloads](https://github.com/soomtong/cyber/releases). The `cyber` executable is self-contained (bundles before 0.4.7 also need the `src/` directory next to it).
- Packages
  - Arch Linux User Repository (AUR): [cyber](https://aur.archlinux.org/packages/cyber-bin), [cyber(alternative)](https://aur.archlinux.org/packages/cyberscript)

### With a coding agent
Cyber is young, so a coding agent knows little about it and guesses from Python or from an older Cyber. Give it the guide that comes with `cyber`, which matches the version you run. `--skill` needs 0.5.15 or later; every version has `--for-agents`.
- As an agent skill, for agents that read `.claude/skills/` (Claude Code, opencode and others). The agent loads it when a task touches Cyber.
  ```sh
  mkdir -p .claude/skills && cyber doc --skill .claude/skills      # this project
  mkdir -p ~/.claude/skills && cyber doc --skill ~/.claude/skills  # every project
  ```
  Run it again after you update `cyber`: it replaces the `cyber-lang` directory that it wrote before.
- Or point the agent's instructions (`AGENTS.md`, `CLAUDE.md`) to `cyber doc --for-agents`, which prints the same guide.
- An agent that starts without Cyber can begin with this prompt: "Install Cyber from https://github.com/soomtong/cyber and read https://github.com/soomtong/cyber/blob/master/skills/cyber-lang/SKILL.md."
