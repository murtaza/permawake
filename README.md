# PermaWake

A tiny macOS menu bar app that keeps your Mac awake, even with the lid closed and no external monitor or power plugged in.

Think Amphetamine's closed-lid mode, without needing the App Store or an Apple ID.

## How it works

- Turning it on runs `pmset -a disablesleep 1`, so closing the lid no longer sleeps the Mac. macOS asks for your admin password.
- It also holds a `PreventUserIdleSystemSleep` power assertion, so the Mac doesn't idle-sleep either.
- Turning it off, or quitting the app, runs `pmset -a disablesleep 0`.
- Safety net: when you're on battery at 15% or lower, it turns itself off.

## Build

Requires the Xcode command line tools (`xcode-select --install`).

```bash
./build.sh
open PermaWake.app
```

Drag `PermaWake.app` into `/Applications` to keep it. To start it at login, add it under System Settings → General → Login Items.

## Touch ID

The first time PermaWake starts, it asks for your admin password once to set up Touch ID. After that, turning it on asks for Touch ID (with your login password as a fallback). Turning it off and quitting need no prompt.

The setup installs `/etc/sudoers.d/permawake`, which lets your user run only `pmset -a disablesleep 0` and `pmset -a disablesleep 1` without a password. If you cancel the first-launch prompt, PermaWake falls back to asking for your password each time it turns on. To set up Touch ID later, run:

```bash
./setup-touchid.sh
```

Tradeoff: any process running as you can now flip that one sleep setting without a password. It can't run anything else as root. Remove it with `sudo rm /etc/sudoers.d/permawake`.

## Use

Click the ☕ icon in the menu bar → **Keep Awake (lid closed OK)**. A filled cup means it's on.

Check that it's working:

```bash
pmset -g | grep SleepDisabled          # 1 = on
pmset -g assertions | grep PermaWake
ioreg -r -k AppleClamshellState -d 4 | grep AppleClamshellState   # Yes = lid closed
```

## Heads up

- While it's on, the Mac won't sleep at all, even in a bag. It can get hot and drain the battery.
- If the app crashes while it's on, sleep stays disabled. Fix it with `sudo pmset -a disablesleep 0`.
