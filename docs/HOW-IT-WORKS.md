# How it works

## Two LG APIs

LG has two ways in, and AC Remote uses both:

| | ThinQ v2 (unofficial) | ThinQ Connect (official) |
|---|---|---|
| What it is | The API the LG ThinQ mobile app uses | LG's public developer API |
| Auth | OAuth refresh token from signing in (`scripts/thinq-login.mjs`) | Personal Access Token from LG's site |
| Used for | Status, power, mode, temperature, fan, **Jet**, **power draw**, air purification | Swing, sleep/on/off timers; fallback for the basics |
| Why | Exposes everything the AC can do, including Jet and live power | Stable and documented, but no Jet and only Low/Mid/High fan |

Reads go to both in parallel and are merged. Commands go to v2 first; if v2 fails and the official API has an
equivalent, the official API is tried instead.

v2 control is a single endpoint, `POST service/devices/{id}/control-sync`, with a body like:

```json
{ "ctrlKey": "basicCtrl", "command": "Set", "dataKey": "airState.wMode.jet", "dataValue": 1 }
```

## What I found on my AC

Everything here was tested live, with the state saved before and restored after each experiment.

- **Fan speeds** in the LG app (1–5) are `airState.windStrength` 2–6, and 8 is Auto. The data model also lists 7
  ("power"). LG's server accepts 7, and the AC **beeps and ignores it**. There is no hidden speed 6.
- **Jet** (`airState.wMode.jet = 1`, Cool mode only) really is a much stronger fan than speed 5. But the firmware pins
  the target to **18 °C**, **any** temperature change, even to 24 or 16, **ends Jet immediately**, and the AC
  **switches Jet off by itself after about 30 minutes**, then stays at 18 °C. (The model also lists a
  `airState.wMode.jetTime` setting of 5–60 minutes; LG accepts writes to it but the AC never reports it back.)
- **Half degrees** (e.g. 24.5) are accepted, so the dial works in 0.5° steps.
- **Power draw**: `airState.energy.onCurrent` reports roughly 1,000–1,100 while cooling hard, which matches watts
  for a unit this size.
- **Air purification** is `airState.wMode.airClean`, a toggle that runs alongside the mode.

## Timed Jet

Because Jet pins 18 °C and can't be combined with a temperature, AC Remote treats it as a session:

1. Save the current mode, temperature and fan speed (`JetSession`, in shared App Group storage).
2. Power on and switch to Cool if needed, then turn Jet on.
3. When the timer runs out, the app (or, as a backup, the widget's timeline) restores: set the saved temperature
   (which ends Jet), then mode, then fan speed. Commands are spaced about a second apart, to be safe with a device
   that processes them one at a time.
4. Because the AC drops Jet after ~30 minutes on its own, the app checks every 30 seconds during a run. If Jet went
   off 25+ minutes after it was last switched on (still Cool at 18 °C), that's the firmware limit, and the app switches
   Jet back on. If it went off sooner, you cancelled it on the remote, so your settings are restored. This is what
   makes 45-, 60- and 90-minute runs real.
5. If you change the temperature yourself during Jet, that becomes the new target and the saved mode/fan come back.
   If someone else turned Jet off in the meantime, nothing is restored.

## Instant, coalesced controls

The first version felt laggy: four quick taps on "+" raised the temperature once. Each tap read the current value,
waited for LG, then saved, so taps 2–4 all started from the same old value.

Now every control:

1. **Updates the saved state first** (optimistic update), so the panel and widget show the change at once and the next
   tap builds on it.
2. **Coalesces temperature sends**: while one is on its way, newer picks only replace the value to send next. One
   sender loop sends the newest value until it stops changing. Four taps = four degrees, usually two requests.
3. **Holds the new value briefly** (about 10 s) against LG's readback, which can still report the old temperature for a
   few seconds.
4. **Rolls back on failure**: if nothing reached the AC (say it's offline), the display returns to the real value.

## The dial

`App/TemperatureRuler.swift` is a custom control rather than a `ScrollView`, so it can make every input feel the same:

- Position is a continuous number in "bar" units (0 = 16 °C, one bar = 0.5 °C), drawn with a `Canvas`. Bars swell
  near the centre with a smoothstep curve, colours come from a blue → periwinkle → orange palette, and a Liquid Glass
  capsule marks the selection.
- **Trackpad**: scroll events from a local `NSEvent` monitor (only while the pointer is over the dial) move the
  position 1:1 with your fingers, including macOS's own momentum. When the events stop, it glides to the nearest bar.
- **Mouse wheel**: one bar per notch. **Click-drag**: follows the pointer, then projects your release velocity.
  **Click a bar**: goes there. **Arrow keys** and VoiceOver adjust it too.
- **Feedback**: every time the nearest bar changes, it plays a click and a trackpad haptic
  (`NSHapticFeedbackManager`). The click is synthesized with `AVAudioEngine`: a few milliseconds of a decaying tone
  plus an inharmonic overtone, higher on whole degrees. No audio files.
- Only when it comes to rest is the value committed (after a short debounce), so a long swipe sends one command.

## Energy estimate

LG reports only the live power draw, no history. While the AC is on, the app reads it every 2 minutes, even with the
panel closed, and appends `(time, watts)` to a small JSON log in the App Group container (8 days kept).

Energy is the area under that curve (trapezoids between readings). Gaps longer than 15 minutes (Mac asleep, app
closed, AC offline) are **not** filled in; the card says how much of the period the readings cover. That's why
totals are shown with "≈".

## App and widget share one engine

- `Shared/` is compiled into both the app and the widget extension: the LG clients, `ACService` (an actor with all the
  control logic).
- **State** (last reading, Jet session, recent temperature pick) lives in App Group `UserDefaults`, so the app picks
  up widget taps and vice versa.
- **Credentials**: you put your tokens in your login Keychain. The app reads them (one-time "Always Allow"), then
  copies them into a data-protection Keychain item in a shared access group so the sandboxed widget can read them
  without prompts. Tokens are never written to disk or logs.
- **Widget buttons** run App Intents (`Button(intent:)`) inside the widget extension (`Widget/WidgetIntents.swift`).
  They're hidden from Siri and the Shortcuts app.

## Project layout

```
App/        Menu bar app: panel UI (PopoverView), dial, energy card, click sounds, app model
Shared/     LG API clients, ACService, models, energy log, Keychain helpers
Widget/     WidgetKit extension and its button actions
Config/     Info.plists and entitlements (values come from Base.xcconfig / Local.xcconfig)
scripts/    thinq-login.mjs (LG sign-in → Keychain), install.sh (build + install)
```

For screenshots while designing: run the built app with `--preview-window --demo [--dark] [--show-energy]` to see the
panel in a normal window with sample data (it never talks to LG in demo mode).

For a demo video: run it with `--showcase [--light]` (a scripted walkthrough with an animated pointer, sample data
only) and record the window with `scripts/record-window.swift` (`swiftc scripts/record-window.swift -o record &&
./record <pid> 23 demo.mov`), which captures the window and the app's click sounds.
