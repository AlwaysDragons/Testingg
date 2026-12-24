# Sideloading Forge (with widgets)

CI builds two unsigned IPAs. Your signing tool signs them, so you don't need a paid developer account.

| IPA | Workflow | What's inside |
| --- | --- | --- |
| `Forge-widgets.ipa` | **iOS IPA (widgets)** (`.github/workflows/ios-ipa-widgets.yml`) | App + `ForgeWidgets` extension: Home Screen, Lock Screen and StandBy widgets, plus the focus timer Live Activity. No Watch app. |
| `Forge.ipa` | **iOS IPA** (`.github/workflows/ios-ipa.yml`) | The app only (phone-only fallback, no widgets). |

## Getting the IPA

1. On GitHub, open **Actions → iOS IPA (widgets)** and pick the newest green run for your branch. You can also start a build with **Run workflow**.
2. Under **Artifacts**, download `Forge-widgets-ipa-<commit>`. GitHub wraps it in a `.zip`, so unzip it to get `Forge-widgets.ipa`.
3. Copy it to your iPhone (Files, AirDrop) or to your computer for Sideloadly.

The IPA is ad-hoc signed and declares the entitlements the signer needs to register:

- **App** (`com.yourname.forge`): HealthKit and the App Group `group.com.raoulreinder.forge`.
- **Widgets** (`com.yourname.forge.widgets`, inside `Forge.app/PlugIns`): the same App Group.

## PPQ-less certificate (Feather, ESign, KSign, GBox, Scarlet …)

1. Import your certificate (`.p12` + password) and its `.mobileprovision` into the signer.
2. Import `Forge-widgets.ipa`.
3. Keep the signing options at their defaults, with these exceptions:
   - **Don't** turn on "Remove plugins", "Remove extensions", "Delete PlugIns" or "Remove widgets". Those options delete the widgets.
   - Leave the bundle id alone if you can. If you change it, let the signer rename the extension too (it must stay `<app id>.widgets`). Most signers do this automatically.
   - Leave entitlements as the profile gives them. Don't strip them.
4. Sign, install, then open Forge once and sign in.

How the widgets get their data with this kind of certificate:

- PPQ-less profiles are usually wildcard profiles, and those normally carry **no App Group**.
- When Forge can't get an App Group, it hands the widget its data through a shared keychain item in `<TEAMID>.forge.shared`. Wildcard profiles normally allow the `TEAMID.*` keychain groups this needs.
- If your profile allows neither, the widgets show **"Open Forge once"** permanently. See [Troubleshooting](#widgets-say-open-forge-once).

Other notes:

- **HealthKit** only works if your profile includes the HealthKit capability. Without it, Health-based numbers (readiness, sleep and so on) stay empty. Everything else still works.
- **Revoked certificate:** if the certificate gets revoked, re-sign with a new one. Your data lives in Supabase, so signing in again brings it back. Widgets may need removing and re-adding.

## AltStore / SideStore (free Apple ID)

1. Install AltStore (with AltServer on your computer) or SideStore, and sign in with your Apple ID.
2. On the iPhone, open the app and go to **My Apps → "+"**, then pick `Forge-widgets.ipa`.
3. If it asks about app extensions, **keep** them.
4. Each install registers 2 App IDs: the app and the widgets.
5. AltStore/SideStore rename the App Group to `group.com.raoulreinder.forge.<TEAMID>` and write the new id into Info.plist (`ALTAppGroups`). Forge reads it from there, so nothing needs changing.
6. Refresh every 7 days: AltStore does it in the background over Wi-Fi, and SideStore with its VPN/pairing file. Or tap **Refresh All**.

## Sideloadly (free Apple ID)

1. Connect the iPhone and open Sideloadly.
2. Drop `Forge-widgets.ipa` onto it and enter your Apple ID.
3. Open **Advanced options**. Leave **"Remove app extensions"** **unticked**: ticking it deletes the widgets. Leave the signing mode as Apple ID sideload, and leave the bundle id as is.
4. Click **Start**. On the iPhone, trust your Apple ID under **Settings → General → VPN & Device Management**.
5. Free Apple ID limits:
   - **3 App IDs per 7 days**, and this IPA uses **2**. Reinstalling with the same ids doesn't use new ones. Changing the bundle id does.
   - Apps expire after **7 days**. Re-run Sideloadly (or its auto-refresh) before then.
   - Your data is in Supabase, so an expired app only needs re-signing.

## Adding the widgets

- **Home Screen**: long-press an empty spot, tap **Edit → Add Widget**, then search **Forge**. You get these widgets:
  - Today (small/medium)
  - Next event
  - Today's workout
  - Habits, which has one-tap check-off
  - Next paycheck
  - Quick capture
  - Tasks (small/medium/large; long-press → Edit Widget to show to-dos, reminders or both), with one-tap check-off
  - Now and next
  - Lawn Bros (Edit Widget: leads or today's jobs)
  - Water and nutrition, with one-tap add water
  - YMCA pay (current shift and pay so far, next paycheck)
  - Gym week
- **Lock Screen**: long-press the Lock Screen and tap **Customize → Lock Screen**. Tap the widget row (or the line above the clock), then pick Forge. You get these widgets:
  - Today
  - Overdue
  - Next event
  - Today's workout
  - Next paycheck
  - Quick capture
  - Tasks left
  - Water
  - Workouts this week
- **Live Activities**: a YMCA shift in progress appears when you open Forge during the shift; the Lawn Bros job timer starts from a job's screen. Turn them on under Settings → Forge → Live Activities if they don't show.
- **Controls** (iOS 18+): Control Center → **+** → search Forge: Quick add, Log water, Log expense. Also available for the Action Button and the Lock Screen corners.
- **StandBy**: put the small Today or Habits widget in a StandBy stack.

Widgets refresh whenever Forge reloads its data, and at least every 30 minutes.

### What works differently when sideloaded

- **Widget taps** (finish a to-do, add water, check off a habit, snooze) are saved on the phone first and sent to your account by Forge. iOS normally runs them inside Forge in the background; if it can't (no App Group and no shared keychain, see below), the tap waits until you next open Forge. Either way nothing is counted twice.
- **The shift Live Activity** only starts when Forge runs during a shift (open it, or a background refresh happens). There's no push server, so it can't start on its own while Forge is closed, and "earned so far" updates when Forge runs; the countdown and progress bar move on their own.
- **Controls** need iOS 18. Signers that strip "unknown" extension points don't affect them: they live in the same widget extension.

## Widgets say "Open Forge once"

This means the widget couldn't read anything the app shared.

1. Open Forge, sign in, and wait for Home to load. Then go back to the widget; it should update within a few seconds.
2. Still showing it? Remove the widget and add it again.
3. Still showing it after Forge has loaded? The signature gave the app and the widget neither a shared App Group nor a shared keychain group. Try these:
   - Re-sign without changing the bundle id, and without stripping entitlements or extensions.
   - With a PPQ-less certificate, try a profile or signer that keeps App Groups or `TEAMID.*` keychain groups.
   - AltStore/SideStore with a free Apple ID supports App Groups, and Forge picks up the renamed group automatically.

The app itself is unaffected: it just can't hand data to the widgets. The Quick capture widget and Live Activities work anyway, because they don't need shared data.

## Live Activities

1. Start a focus timer in Forge (any area → focus).
2. A countdown appears on the Lock Screen and, on iPhones that have one, in the Dynamic Island.
3. If it doesn't show, check **Settings → Forge → Live Activities** is on.

Live Activities are drawn by the widget extension, so you need `Forge-widgets.ipa` for them; the phone-only `Forge.ipa` doesn't have them. They don't use the App Group, so they work with any signing.

## Fallback: phone-only IPA

If a signer refuses the extension, or you're out of free App IDs, install `Forge.ipa` from **Actions → iOS IPA** instead. It's the same app without widgets or Live Activities, and it uses 1 App ID.

## For developers: the App Group id

The id `group.com.raoulreinder.forge` appears in four places that should agree:

1. `APP_GROUP_ID` in `project-sideload.yml`. It's written into both Info.plists as `ForgeAppGroup`.
2. The entitlements in `project-sideload.yml` and `project.yml`.
3. `AppGroup.id` in `Forge/Shared/WidgetShared.swift`.

At runtime, `AppGroup` tries these ids in order and uses the first one iOS grants a container for:

1. `ForgeAppGroup`
2. The `ALTAppGroups` ids
3. The hardcoded id
4. Each of those with `.<TEAMID>` appended. The team id is read from the app's own keychain access group.

If none of them work, `WidgetSnapshot` uses the shared keychain item. If that's not allowed either, the widgets show "Open Forge once". Nothing crashes.

To use a different group, change all of the above and rebuild.
