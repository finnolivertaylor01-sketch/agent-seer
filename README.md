# Agent Seer

A Liquid Glass bubble in your menu bar that shows what your Claude runs are doing (Claude Code, chats and Claude Design), so you know when it's your turn. Everything stays on your Mac.

Needs macOS 26 and Apple's free Command Line Tools (or Xcode 26).

## Install with Claude Code

Paste this into Claude Code:

```text
Install Agent Seer on my Mac by following
https://github.com/finnolivertaylor01-sketch/agent-seer/blob/main/INSTALL.md
```

Claude Code builds the app on your Mac, puts it in Applications and opens it. It asks before installing Apple's free developer tools if you don't have them. [INSTALL.md](INSTALL.md) is exactly what it follows.

## Install by hand

```bash
./scripts/bundle.sh release
cp -R "build/Agent Seer.app" /Applications/
open "/Applications/Agent Seer.app"
```

The first launch opens a short setup window that connects Claude Code and asks for Accessibility.

## Develop

- `swift build`, `swift test`
- `scripts/run.sh` rebuilds and relaunches.
- Tunables: `Sources/AgentSeerCore/GlassConfig.swift` (look) and `Config.swift` (placement).
- Dev menu: `defaults write dev.agenthands.AgentHands devMenu -bool true`, then relaunch.

## Privacy

No network, no account. The Claude Code hook records only which event happened in each session (never prompts or replies), in `~/.agenthands/sessions`. Chats and Design runs are read from Claude's window through Accessibility. Remove the hook with `"/Applications/Agent Seer.app/Contents/MacOS/AgentSeer" --uninstall-hooks`.

## License

MIT. See [LICENSE](LICENSE).
