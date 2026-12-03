# Setup

About 15 minutes. You'll need a Mac on macOS 26 or later, Xcode 26+, an LG air conditioner that already works in
the LG ThinQ app, and Node.js 18+ (`node --version`; install from nodejs.org or `brew install node`).

## 1. Get the code

```bash
git clone https://github.com/lilpopo7/lg-ac-remote-mac.git
cd lg-ac-remote-mac
```

## 2. Your settings (`Local.xcconfig`)

```bash
cp Local.xcconfig.example Local.xcconfig
open -e Local.xcconfig
```

Fill in four values:

| Setting | What to put |
|---|---|
| `DEVELOPMENT_TEAM` | Your Apple Team ID. Open Xcode → Settings → Accounts, add your Apple ID if needed (a free account is fine), select your team: the 10-character ID is shown there. Or open `ACWidget.xcodeproj`, pick the ACWidget target → Signing & Capabilities, choose your team, and copy the ID Xcode writes. |
| `BUNDLE_ID_PREFIX` | Anything unique to you in reverse-DNS form, e.g. `com.yourname`. |
| `AC_COUNTRY` | The country of your LG ThinQ account, as a 2-letter code: `US`, `GB`, `NG`, `IN`, `DE`… |
| `AC_LANGUAGE` | Language and country, e.g. `en-US`, `en-GB`, `en-NG`. |

`Local.xcconfig` is git-ignored, so your IDs never end up in a commit.

## 3. LG Personal Access Token (official API)

The official **ThinQ Connect** API is used for swing, timers and as a fallback.

1. Go to LG's token page, **https://connect-pat.lgthinq.com**, and sign in with your LG ThinQ account.
2. Create a token and give it access to read and control devices.
3. Store it in your Keychain. This command asks for the token (paste it; nothing is shown) and saves it:

```bash
security add-generic-password -U -s lg-thinq-pat -a ac-widget -w
```

> The `-w` flag at the end with no value makes `security` prompt for the token, so it never lands in your shell history.

## 4. LG sign-in (ThinQ v2 API)

Jet, power draw, half-degree temperatures and fast status come from the API the LG ThinQ mobile app uses. Sign in once:

```bash
node scripts/thinq-login.mjs --country US --language en-US
```

(Use the same country and language as in step 2.)

1. The script prints a link. Open it and sign in the way you normally sign in to LG ThinQ (LG account, Google, Apple…).
2. After signing in, the browser lands on a page ending in `/login/iabClose`. It may be blank or show an error; that's
   expected. Copy the **full address** from the address bar.
3. Paste it into the terminal. The script exchanges it for a refresh token and saves it to your Keychain
   (service `lg-thinq-refresh`, account `ac-widget`) without displaying it.

The code in that address works once and expires quickly, so paste it straight away. If it fails, run the script again.

## 5. Build and install

```bash
./scripts/install.sh
```

This builds the app and copies it to `/Applications/AC Remote.app`. You can also open `ACWidget.xcodeproj` in Xcode,
choose the **ACWidget** scheme and **My Mac**, and press Run.

## 6. First launch

- macOS asks whether **AC Remote may use** the `lg-thinq-pat` and `lg-thinq-refresh` Keychain items. Enter your Mac
  password and click **Always Allow** (once for each). The app then keeps a copy in its own protected Keychain group so
  the widget can use it too.
- Click the **AC icon in the menu bar** to open the panel.
- Optional: ••• → **Launch at Login**.

## 7. Add the widget

Right-click the desktop → **Edit Widgets**, search for **AC Remote**, and drag in the small or medium size.

## 8. Siri and Shortcuts

Open the Shortcuts app: AC Remote's actions are listed under **AC Remote** (Start Jet, Stop Jet, Set Temperature,
Fan Speed, Mode, Max Cool, Sleep Timer, Air Purification, Status…). Siri phrases include "Start Jet on AC Remote",
"Make AC Remote cooler" and "AC Remote status".

---

## Troubleshooting

**I can't see the menu bar icon.** macOS hides menu bar icons that don't fit, behind the notch on MacBooks. ⌘-drag
other icons out of the menu bar, and check System Settings → Menu Bar → "Allow in the Menu Bar". You can always open
the panel as a window by launching AC Remote again (Spotlight, Launchpad or Finder) while it's running.

**"The AC isn't connected to LG's servers right now."** The AC itself is offline (power cut, Wi-Fi). If it's also
offline in the LG ThinQ app, power-cycle the AC.

**"LG sign-in expired or failed."** Run step 4 again.

**Swing / timers don't work but everything else does.** Those use the official API. Check the token from step 3. The
app picks LG's regional server from your country; if it guesses wrong, set `AC_THINQ_REGION = aic` (Americas),
`eic` (Europe, Middle East, Africa) or `kic` (Asia-Pacific) in `Local.xcconfig` and reinstall.

**The widget still shows an old design after an update.** Bump `CURRENT_PROJECT_VERSION` in the project, reinstall,
and if needed remove and re-add the widget. macOS caches widgets per version.

**Build error about signing / team.** `DEVELOPMENT_TEAM` in `Local.xcconfig` is missing or wrong, or
`BUNDLE_ID_PREFIX` is already taken by someone else's Apple ID: pick a more unique one.

**Signing in with a different LG account or region.** Run steps 3 and 4 again; the new tokens replace the old ones.
