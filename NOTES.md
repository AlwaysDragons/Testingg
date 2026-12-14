# NOTES (dev map for the auto-improve loop)

## Two projects in this repo
- `ios/`: Forge, a SwiftUI iOS 17 life dashboard (main focus). Spec in `ios/CLAUDE.md`, history in `ios/PROGRESS.md`, device testing in `ios/TESTING.md`.
- root (`src/`, `tests/`, alembic): dropship-mp, a Python marketplace bot (Phase 0 scaffold). Not the focus.

## Forge stack
- SwiftUI + @Observable stores. `Forge/Life/` is the dashboard (stores `*Store.swift`, views `Life/Views/`). `Forge/App`, `Logic`, `Models`, `Services`, `Views` are the original Hevy/HealthKit app and are PROTECTED: additive changes only.
- Design system in `Forge/Design/` (DS tokens, DSCard, StatView, ListRow, RowValue, SectionHeader, EmptyState). Use only these.
- Decoding: `LifeCoding.decoder` uses convertFromSnakeCase, so don't write snake_case CodingKeys.
- Backend: Supabase. `ios/supabase/migrations/*.sql` (`ai_*` plpgsql RPCs, RLS everywhere), Edge Functions `ai-agent` (Claude tool calling, `tools.ts` and `tasks.ts`) and `forge-mcp` (Claude connector).

## How to test (in this container)
- SQL: `S=/tmp/claude-0/s/538096705099/scratchpad/sqltest; $S/reset.sh && $S/sql.sh ios/supabase/tests/<file>.sql`. Run each test file on a fresh reset. Tests: `friends_test.sql`, `review_fixes_test.sql`.
- Deno: `cd ios/supabase/functions && $DENO test -A --quiet ai-agent/ forge-mcp/`. DENO is `/tmp/claude-0/s/538096705099/scratchpad/deno/node_modules/@deno/linux-x64-glibc/deno`.
- Swift: there is no toolchain here. Pushing runs the macOS CI, which compiles the app. Check it with `gh api "repos/AlwaysDragons/Testingg/actions/runs?branch=auto-improve&per_page=1"`.
- `gh` works only through `gh api` (REST); GraphQL is blocked.

## Known issues / open items
- `LifeStore.reload()` doesn't clear `lastError` on success.
- `LifeStore.createReminder`, `addItem` and `addLog` return no success flag, so views clear the text before knowing whether the save worked.
- `HabitsStore.log` swallows errors.
- `ai_list_reminders` returns everything when no range is given.
- `ai_upsert_item` reopening an item leaves progress at 100.
- Insights check-ins use the server's `current_date`.
