# RadianTweaks

Small tweaks for [Radian](https://radian.to), with a page of their own in its settings.

Unofficial, and not affiliated with Lustral Studio. Needs Apple silicon and macOS 27.

## Install

1. Install Radian and open it once.
2. Install Apple's developer tools: `xcode-select --install`
3. In this folder, run `./install.sh`, then quit and reopen Radian.

The tweaks are in **Radian > Settings > Tweaks**. If macOS blocks the install, turn on your terminal in **System Settings > Privacy & Security > App Management** and run it again.

Every tweak starts off, except **Hide Modified Warning**. Radian shows a warning in its toolbar when it has been changed, and RadianTweaks changes it, so that one starts on. Turn it off to see the warning.

## Passkeys

Apple only lets browsers it has approved use passkeys, and Radian isn't one yet. With **Passkeys** on, a small Safari window asks for them instead, with your passkeys from Apple Passwords. If Safari wasn't open, it closes again afterwards.

It needs two things turned on, and tells you if one is missing:

- **Allow JavaScript from Apple Events**, in Safari's settings under **Developer**. That tab shows up after you turn on **Advanced > Show features for web developers**. Any app you allow to control Safari can then run scripts on its pages.
- Permission to control Safari, which macOS asks for the first time. It calls RadianTweaks `safari-passkey`. If you said no, turn it on in **System Settings > Privacy & Security > Automation**.

Suggesting passkeys while you type in a field, and passkeys in a frame inside another site, don't work. If you have an extension that does the same thing, turn it off.

## The `radiantweaks` command

`install.sh` also adds this if you have [Rust](https://rustup.rs). Changes show up in Radian straight away.

| Command | What it does |
|---|---|
| `radiantweaks list` | Shows the tweaks and which are on |
| `radiantweaks on "Hide Add Tab Button"` | Turns tweaks on. `off` and `toggle` work the same way |
| `radiantweaks pause`, `resume` | Turns every tweak off, and back on |
| `radiantweaks export tweaks.json`, `import` | Saves which tweaks are on, and loads them again |
| `radiantweaks status`, `doctor` | Shows what's installed, and fixes it |
| `radiantweaks update` | Installs the latest RadianTweaks |
| `radiantweaks update-radian` | Updates Radian |
| `radiantweaks restore` | Puts the original Radian back. `--purge` deletes RadianTweaks too |

## Updating

**Radian** doesn't update while it has tweaks in it. It still checks each time it opens, and **Settings > Tweaks** shows whether it's up to date. When there's an update, press Radian's blue update button in the toolbar, or **Relaunch to Update** in **Settings > Tweaks**: Radian reopens without tweaks, you install the update as usual, and the tweaks come back by themselves.

**RadianTweaks** updates by itself when Radian quits, unless you built it from source. Then it's `git pull && ./install.sh`.

## If something goes wrong

If Radian crashes twice in a row, the next launch has every tweak off. Turn them back on in **Settings > Tweaks**. If it still crashes, RadianTweaks leaves itself out completely.

If an update changes something a tweak needs, that tweak turns itself off and says so in Settings.

## What it changes

Radian's copy of the Sparkle framework gets one extra line that loads the add-on, and a signature made on your Mac. Radian's own executable isn't touched, so your access and iCloud keep working. The original framework, the add-on and a log are in `~/Library/Application Support/RadianTweaks`.

The add-on runs inside your browser with everything Radian is allowed to do, like using your camera, microphone and iCloud. Any software running as you could replace it. Only install it if you're fine with that.

## License

[MIT](LICENSE)
