# Supabase setup from Windows (PowerShell)

About 15 minutes. You need Node.js (nodejs.org → LTS → install with the defaults) and Git.

## 1. Create the project (browser, once)
1. **supabase.com** → sign up → **New project**. Name it `forge`, pick the closest region, and save the database password in your password manager.
2. Wait about 2 minutes for it to start.
3. **Project Settings → General**: copy the **Reference ID** (e.g. `abcd1234efgh`).

## 2. Get the code
```powershell
cd $HOME
git clone https://github.com/AlwaysDragons/Testingg.git
cd Testingg\ios
git checkout phase-20-memory
```
(Already cloned? `cd $HOME\Testingg\ios; git pull`.)

## 3. Push the database and deploy the functions
Run these from the `ios` folder:
```powershell
npx supabase login
npx supabase link --project-ref YOUR_REF
npx supabase db push
npx supabase functions deploy ai-agent forge-mcp --use-api
```
- `login` opens your browser. Approve it there.
- `link` asks for the database password from step 1.
- `db push` lists every migration and asks you to confirm. Type `y`.
- `--use-api` deploys without Docker.

## 4. Claude API key
Pick one:
- **In the app:** Settings → API keys → paste your Claude key. It stays on your phone.
- **On the server:** create a key at **console.anthropic.com** (set a monthly limit under Billing → Limits), then run:
  ```powershell
  npx supabase secrets set ANTHROPIC_API_KEY=your-key
  ```

## 5. Sign-in by email code (browser)
1. **Authentication → Sign In / Providers → Email**: enabled.
2. **Authentication → Email Templates → Magic Link**: replace the body with
   ```
   <h2>Your sign-in code</h2>
   <p>{{ .Token }}</p>
   ```
3. Once you've signed in from the app: **Sign In / Providers → turn off "Allow new users to sign up"**. Then nobody else can make an account.

## 6. Connect the app
**Project Settings → API**: copy the **Project URL** and the **anon / publishable key**.
In Forge: Settings → Cloud sync → paste both → **Connect** → enter your email → type the code.
Never put the `service_role` key in the app.

## Later updates
After I add new migrations or change a function:
```powershell
cd $HOME\Testingg\ios
git pull
npx supabase db push
npx supabase functions deploy ai-agent forge-mcp --use-api
```

## If something goes wrong
- `npx` isn't recognized → install Node.js, then open a new PowerShell window.
- `db push` fails partway → copy the error and send it to me. Nothing already applied gets undone.
- The chat says "Add your Claude API key" → do step 4.
