# Changelog (auto-improve loop)
- Memory: the "Add something to remember" field now saves on Return (a multi-line field swallowed Return as a newline, so nothing could be added).
- Chat: action chips now show "Saved to memory", "Forgot" and "Logged time together" (those tools ran silently before).
- Memory: multi-line memories stay one line in the chat prompt, and "%"/"_" in a memory search are matched literally instead of as wildcards (migration 18).
- People: optional phone number (editor, assistant) with one-tap Call and Text rows on the person screen, so clients and friends are a tap away (migration 19).
- Siri / Shortcuts: "Remember something in Forge" saves a memory hands-free (e.g. a client detail while driving).
- Memory: swipe right to star/unstar a memory, so key facts always stay in the assistant's context.
- CI: new "iOS IPA" workflow builds an unsigned Forge.ipa (phone-only) as a downloadable artifact for sideloading.
- People: one-tap "Call back tomorrow" on a person with a phone number creates a 9:00 reminder (DST-safe date).
- Memory: text typed in Settings is trimmed to 500 chars (the DB limit) instead of failing with "Couldn't save".
