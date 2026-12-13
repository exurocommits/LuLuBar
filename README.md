# LuLuBar

A lightweight, zero-dependency macOS menu bar companion for [Objective-See's LuLu](https://objective-see.org/products/lulu.html) firewall.

> **Disclaimer:** LuLuBar is an independent, unofficial open-source companion app for LuLu. It is not affiliated with or endorsed by Objective-See.

## Features

- **Menu bar throughput meter:** Live upload/download rates with tabular digits and a dual 6-column log-scaled LED activity bar.
- **5-minute dual traffic graph:** Rolling 5-minute upload (purple) and download (blue) histogram with optional Tailscale tunnel throughput indicator.
- **LuLu status & rule count:** Detects whether the LuLu Network Extension is active, waiting for approval, or not installed, shows passive-mode status and rule count, and provides one-click shortcuts to LuLu Rules & Settings and macOS Network Extensions.
- **Per-process recent activity:** Groups processes by outer `.app` / `.systemextension` bundle over a rolling 5-minute window. Click any process to inspect active remote sockets tagged by route (`LAN`, `WAN`, `Tailscale`, `Local`) with one-click endpoint copy.
- **Pause / resume & Launch at Login:** Pause live graph sampling anytime or install a per-user `LaunchAgent` toggle.

## How It Works (Read-Only)

LuLuBar never modifies LuLu rules, firewall state, or system extensions. It only reads standard macOS / user-accessible telemetry:

- Interface counters via `getifaddrs` (`AF_LINK`)
- Per-process external deltas via `/usr/bin/nettop`
- Active sockets (only while popover is open) via `/usr/sbin/lsof`
- Extension state via `/usr/bin/systemextensionsctl list`
- LuLu rule count (if readable) from `/Library/Objective-See/LuLu/rules.plist`

## Requirements

- macOS 14 (Sonoma) or later
- Swift 6.0+ / Xcode Command Line Tools (`xcode-select --install`)
- [LuLu](https://objective-see.org/products/lulu.html) installed in `/Applications/LuLu.app`

## Build & Install

```bash
git clone https://github.com/exurocommits/LuLuBar.git
cd LuLuBar
./build_app.sh
open ~/Applications/LuLuBar.app
```

`build_app.sh` compiles a release binary (`swift build -c release`), bundles `~/Applications/LuLuBar.app` (`LSUIElement = true`), and ad-hoc signs it with `codesign`.

## License

MIT — see [LICENSE](LICENSE).
