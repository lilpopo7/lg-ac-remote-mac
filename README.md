# AC Remote

**A Liquid Glass menu bar app and desktop widget for LG ThinQ air conditioners on macOS.**

Unofficial. Not affiliated with, endorsed by or supported by LG Electronics.

<p align="center">
  <img src="docs/images/panel-light.png" width="300" alt="AC Remote panel, light mode">
  &nbsp;&nbsp;
  <img src="docs/images/panel-dark.png" width="300" alt="AC Remote panel, dark mode">
</p>

## Why

The LG ThinQ app's fan tops out at speed 5. The AC can blow much harder, but only in **Jet** mode, and Jet pins the
temperature to 18 °C and ends the moment you touch the temperature. So you either freeze, or babysit the remote.

AC Remote makes Jet a **timed boost**: strongest fan for 30 minutes (or whatever you pick), then it puts your previous
temperature, mode and fan speed back by itself. Around that, it's the remote I wanted on my Mac:

- **Side-scrolling temperature dial.** Swipe, scroll, drag or click: bars in half degrees that click (sound and
  trackpad haptic) as they pass the centre, and settle exactly on a value before anything is sent.
- **Instant controls.** Every tap shows immediately; rapid taps add up (4 taps = 4 degrees); bursts are coalesced into
  one command to LG.
- **Energy history.** Live power draw, "≈ kWh today", and a 24-hour / 7-day chart, estimated from the AC's own power
  readings.
- **Interactive widget.** Small and medium sizes: temperature, Jet, Max cool, power, and a tap-to-set colour bar.
- **Siri & Shortcuts.** "Start Jet on AC Remote", "Make AC Remote cooler", fan speed, mode, timers, status, air purification.
- Mode, fan (1–5 / Auto), swing, sleep / on / off timers, air purification (ionizer), Max cool preset.
- Light and dark mode; the background tints blue → orange with the temperature you pick.

<p align="center">
  <img src="docs/images/energy-24h.png" width="300" alt="Energy history, last 24 hours">
</p>

## Requirements

- A Mac running **macOS 26 (Tahoe) or later**, with **Xcode 26+** (free).
- An **LG air conditioner** already set up in the **LG ThinQ** app (Wi-Fi models).
- A free **Apple ID** for code signing (no paid developer account needed).
- **Node.js 18+**, only for the one-time sign-in script.

## Get started

Setup takes about 15 minutes: **[docs/SETUP.md](docs/SETUP.md)**.

In short:

1. Clone this repo and copy `Local.xcconfig.example` to `Local.xcconfig` (your Apple team ID, a bundle ID prefix and
   your LG country).
2. Get an LG **Personal Access Token** and store it in your Keychain.
3. Run `node scripts/thinq-login.mjs --country XX --language xx-XX` and sign in to LG. It stores a refresh token in
   your Keychain.
4. Build with Xcode, copy the app to /Applications, open it.

## How it works

The interesting parts (LG's two APIs, what Jet actually does, the fan speed that doesn't exist, how the dial and energy
estimate work) are written up in **[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md)**.

## Compatibility

Built and tested on one AC: an LG dual-inverter split unit (ThinQ model `RAC_056905_WW`). Other LG ThinQ air
conditioners that use the same ThinQ v2 data model should mostly work. Features such as Jet, half-degree targets, the
power reading and air purification depend on the model. If something doesn't work on yours, open an issue with your
model name.

Only the first air conditioner on your LG account is controlled.

## Privacy & security

- No server of its own: the app talks only to LG's servers, the same ones the LG ThinQ app uses.
- Your LG credentials are stored **only in the macOS Keychain**. The sign-in script never prints or saves the token
  anywhere else.
- Energy history stays on your Mac.

## Disclaimer

This project uses LG's **unofficial** ThinQ v2 API (the one the LG ThinQ mobile app uses) alongside the official
ThinQ Connect API. LG can change or block the unofficial API at any time. Use at your own risk. "LG" and "ThinQ" are
trademarks of LG Electronics; they're used here only to describe compatibility.

## License

[MIT](LICENSE)
