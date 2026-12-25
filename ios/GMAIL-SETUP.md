# Gmail in Forge: one-time setup

Forge signs in to your Google account itself, with no Google SDK. The assistant can then:

- read recent inbox emails when you ask about email (sender, subject, date and snippet only),
- learn your writing style from your last 40 sent emails,
- save Gmail drafts in your voice after you tap **Confirm** on the card,
- send an email only after you tap **Confirm** on a separate "Send email to …?" card. A sent email can't be undone.

You need your own Google Cloud OAuth client ID. It's free and takes about 5 minutes. The client ID is not a secret
(an iOS client has no secret), so it's saved in the app's settings. Your Google tokens stay in this phone's Keychain.

## 1. Create the Google Cloud project

1. On a computer, open <https://console.cloud.google.com> and create a new project (any name, e.g. "Forge").
2. **APIs & Services → Library**: search for **Gmail API** and click **Enable**.

## 2. OAuth consent screen

1. **APIs & Services → OAuth consent screen** (called "Google Auth Platform" in newer consoles).
2. User type: **External**. Fill in the app name (Forge) and your email for support and developer contact.
3. **Audience / Test users**: add your own Gmail address. Leave the app in **Testing**.
4. **Data access / Scopes**: add these three scopes:
   - `https://www.googleapis.com/auth/gmail.readonly`
   - `https://www.googleapis.com/auth/gmail.compose`
   - `https://www.googleapis.com/auth/gmail.send`

## 3. Create the iOS OAuth client

1. **APIs & Services → Credentials → Create credentials → OAuth client ID**.
2. Application type: **iOS**.
3. Bundle ID: the bundle ID of the Forge build on your phone. Forge shows it in
   **Settings → Assistant → Gmail → One-time setup**, step 6. For the sideloaded build (xtool.yml) it is
   `com.raoulreinder.forge`; the Xcode projects default to `com.yourname.forge` unless you changed
   `PRODUCT_BUNDLE_IDENTIFIER` in project.yml / project-phone.yml / project-sideload.yml.
4. Leave App Store ID and Team ID empty. Create, then copy the **Client ID**
   (it looks like `1234567890-abc123.apps.googleusercontent.com`).

## 4. Connect in Forge

1. Open **Settings → Assistant → Gmail**.
2. Paste the client ID and tap **Save client ID**.
3. Tap **Connect Gmail**, pick your account. Google says "Google hasn't verified this app": tap **Continue**
   (it's your own project), then allow the three permissions.
4. Tap **Learn my style**. With a Claude key in Settings → API keys, Claude writes a one-line summary (your emails go
   straight to Anthropic with your key; only the summary is kept, on the phone). Without a key, the phone builds the
   summary with simple rules.

## How it works

- Sign-in: OAuth 2.0 authorization code flow with PKCE (S256) in `ASWebAuthenticationSession`. The redirect is the
  reversed client ID, `com.googleusercontent.apps.<id>:/oauthredirect`. The auth session catches it directly, so it
  isn't listed in Info.plist (the client ID is only known once you paste it); `forge://` is unchanged.
- Tokens: refresh and access tokens in the Keychain (`gmail.refresh`, `gmail.access`), refreshed automatically.
- Chat: every message carries "Gmail: connected" and your style line. A short "Recent emails" list (15 newest inbox
  emails, no bodies) is added only when your message mentions email, inbox, Gmail, a draft or a reply.
- Server: the `ai-agent` function has two device-only proposal tools, `gmail_create_draft` and `gmail_send`. They never
  touch the database or Google; the phone runs them after Confirm. **Redeploy `ai-agent`** after pulling this change.
- **Sign out** revokes Forge's access at Google and deletes the tokens and style summary from the phone.

## Troubleshooting

- "doesn't look like an iOS client ID": you created a Web client. Create an **iOS** client instead.
- `Error 400: redirect_uri_mismatch` or `invalid_request`: the bundle ID on the OAuth client doesn't match the app.
- `access_denied` / "app is blocked": add your address under Test users.
- Asked to connect again after about a week: Google expires refresh tokens for apps in Testing after 7 days.
  Publishing the consent screen to Production removes that, but Gmail scopes then need Google's verification;
  for personal use, reconnecting weekly is the simple option.
