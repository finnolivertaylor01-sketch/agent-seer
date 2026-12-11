# Installing Agent Seer (instructions for Claude Code)

The user pasted a prompt asking you to install Agent Seer by following this file. Work through the steps in order. Tell the user briefly what each step is doing. Stop and explain if a step fails.

## What Agent Seer is

Agent Seer is a small macOS menu bar app. It shows a glass bubble in a corner of the screen that tracks the user's Claude runs (Claude Code, Claude chats and Claude Design), so they can see when one has finished or needs them. Everything stays on their Mac: no network, no account.

Installing it:

- builds the app from this repository on the user's Mac and puts it in `/Applications`
- may install Apple's free Command Line Tools, but only if the user agrees

Installing it does not:

- change `~/.claude/settings.json`. The app's own setup window asks the user before it connects to Claude Code. Do not edit that file yourself.
- need Screen Recording permission. Never ask for it.

Tell the user this in two or three sentences before you start.

## 1. Check the Mac

Run `sw_vers -productVersion`.

Agent Seer needs **macOS 26 or later**. If the major version is lower than 26, tell the user Agent Seer needs macOS 26 and stop.

## 2. Check for Apple's developer tools

Run `xcode-select -p` and `swift --version`.

- **Both succeed and Swift is 6.2 or later:** go to step 3.
- **Either fails:** the Mac doesn't have Apple's developer tools. Ask the user, in these words or close to them:

  > Agent Seer is built on your Mac, which needs Apple's free Command Line Tools (about 1.3 GB, from Apple). OK to install them?

  - **Yes:** run `xcode-select --install`. Apple's installer window opens. Tell the user to click **Install** and to tell you when it has finished. Then run `swift --version` again to confirm.
  - **No:** explain that Agent Seer can't be built without them, and stop.
- **Swift is older than 6.2:** tell the user to update Xcode or the Command Line Tools from Software Update, and stop.

## 3. Get the code

Clone the repository into the user's home folder:

```bash
git clone https://github.com/finnolivertaylor01-sketch/agent-seer.git ~/agent-seer
```

If `~/agent-seer` already exists and is this repository, run `git -C ~/agent-seer pull` instead. If it exists but is something else, ask the user where to put the code.

## 4. Build the app

```bash
cd ~/agent-seer && ./scripts/bundle.sh release
```

The first build takes a minute or two. It ends by printing `build/Agent Seer.app`. If it fails, show the user the last lines of the error and stop.

## 5. Install and open it

If Agent Seer is already running, quit it first with `pkill -x AgentSeer`. Then:

```bash
rm -rf "/Applications/Agent Seer.app"
cp -R ~/agent-seer/build/"Agent Seer.app" /Applications/
open "/Applications/Agent Seer.app"
```

Only remove `/Applications/Agent Seer.app`, nothing else.

## 6. Hand over to the app

Tell the user that Agent Seer's setup window has opened and takes three short steps:

1. **Connect Claude Code.** The app asks before adding its hook to `~/.claude/settings.json`, and backs the file up first. The hook notes only when a run starts, waits or finishes, never prompts or replies.
2. **Allow Accessibility,** so it can see Claude chats and Design. The window links to the right place in System Settings.
3. **App styles (optional):** pick apps, or the Desktop, where the bubble should use a different look.

Do not do these steps for the user.

## 7. Report back

Tell the user, briefly:

- the app is in `/Applications/Agent Seer.app`, and the code is in `~/agent-seer`
- the bubble shows up in the corner of the screen, and its menu bar icon has the settings
- **to remove it:** ask Claude Code to uninstall Agent Seer. That means running `"/Applications/Agent Seer.app/Contents/MacOS/AgentSeer" --uninstall-hooks` (takes its hook out of `~/.claude/settings.json`), quitting the app with `pkill -x AgentSeer`, then deleting `/Applications/Agent Seer.app` and `~/agent-seer`. Ask the user before deleting anything.

## Updating later

If the user asks to update Agent Seer: run `git -C ~/agent-seer pull`, then do steps 4 and 5 again. After an update macOS may ask for Accessibility again, because the new build is a new app to it. If so, tell the user to switch Agent Seer off and on under System Settings → Privacy & Security → Accessibility.
