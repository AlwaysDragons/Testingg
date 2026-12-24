You are setting up the Supabase backend for my iOS app "Forge" on this Windows PC. Use PowerShell. Work step by step, check each step's output before moving on, and stop and tell me if anything fails.

Rules:
- Never print, log, save or send back the database password, the service_role key, an access token or any Anthropic key. When a step needs one of those, pause and let me type it into the prompt myself.
- Don't delete any data, projects or files. Don't change any existing Supabase project except the one I name.
- Don't commit or push anything to git.

Steps:
1. Check that Node.js and Git are installed (`node -v`, `git -v`). If one is missing, tell me to install it (Node.js LTS from nodejs.org, Git from git-scm.com) and stop.
2. Get the code:
   - If `$HOME\Testingg` doesn't exist, clone it: `git clone https://github.com/AlwaysDragons/Testingg.git $HOME\Testingg`
   - Then `cd $HOME\Testingg; git fetch origin phase-20-memory; git checkout phase-20-memory; git pull`
   - Then `cd ios`
3. Ask me for the Reference ID of my Supabase project (supabase.com → my project → Project Settings → General). If I don't have a project yet, tell me to create one at supabase.com (name it "forge", save the database password), then ask again.
4. Run `npx supabase login`. It opens a browser where I approve the login; wait for me.
5. Run `npx supabase link --project-ref <REF>`. It asks for the database password, which I'll type myself.
6. Run `npx supabase db push`. Show me the list of migrations it will apply, and confirm with `y` only after I agree.
7. Run `npx supabase functions deploy ai-agent forge-mcp --use-api`.
8. Check the result with `npx supabase functions list`: both `ai-agent` and `forge-mcp` should be listed as ACTIVE.
9. Get the app's connection details with `npx supabase projects api-keys --project-ref <REF>`. Report only the `anon` (publishable) key and never the `service_role` key. The Project URL is `https://<REF>.supabase.co`.

When you're done, send me exactly this report and nothing secret:

```
FORGE SETUP REPORT
Project URL: https://<REF>.supabase.co
Anon key: <anon public key>
Migrations: <applied / already up to date / failed: error>
Functions: ai-agent <ACTIVE?>, forge-mcp <ACTIVE?>
Problems: <none, or the exact error text>
```

Then remind me of these manual steps:
- Supabase dashboard → Authentication → Email Templates → Magic Link: replace the body with `<h2>Your sign-in code</h2><p>{{ .Token }}</p>` so the app gets a 6-digit code.
- In Forge: Settings → Cloud sync → paste the Project URL and anon key → Connect → sign in with my email code.
- In Forge: Settings → API keys → add my Claude key (it stays on the phone).
- After my first sign-in: Authentication → Sign In / Providers → turn off "Allow new users to sign up".
