# SleepFactor for iPhone

A native app for iOS 18 and later. It uses Apple's own frameworks plus one package, Supabase's `Auth`.

| Folder | What it is |
| --- | --- |
| `SleepFactorKit` | The calculations and the database format. No screens, so it is tested on its own. |
| `SleepFactor` | The app: `App` holds state, sync and Apple Health, `Views` holds the screens. |
| `tools/parity-fixtures.mjs` | Runs the previous app's code to produce the answers the tests compare with. |

## Run it

1. Open `SleepFactor/SleepFactor.xcodeproj` in Xcode 26 or later and press Run. Without any settings the app offers sample data.
2. To use real accounts, copy `SleepFactor/Secrets.example.xcconfig` to `Secrets.xcconfig` and fill it in. Git ignores the copy.

The Debug app is `com.sleepfactor.app.dev`, so it installs beside the App Store app (`com.sleepfactor.app`).

Tests: `swift test --package-path apple/SleepFactorKit`

## What it needs from Supabase

Nothing new. The app works with the database as it is, needs no migration, and can share it with the previous app.

**Sign-in:** email, Apple (`signInWithIdToken`; both bundle ids must be allowed client ids) and Google (in a web page). The redirect addresses `sleepfactor://signed-in` and `sleepfactor://reset-password` must be allowed under Authentication > URL Configuration.

**Tables:** the exact columns are in `DatabaseRead.swift` (reads) and `PendingWrite.swift` (writes). Row rules limit every request to the signed-in person.

| Table | Used for |
| --- | --- |
| `users` | First name, reminder times, whether set-up is finished. The row must exist, created by the `handle_new_user` trigger. |
| `habits`, `habit_logs` | Habits and daily entries, including activity from Apple Health |
| `habit_consumption_events`, `consumption_options` | Drinks, and the list to pick from |
| `sleep_data` | One row for each night, dated by the morning, plus two morning scores |
| `user_subjective_measures`, `subjective_score_entries` | Other morning questions and scores |

**Function:** `delete-account`.

**No longer used by this app:** the `drug_levels` and `insights_cache` tables and every RPC (`get_home_dashboard_data`, `get_habit_logging_state` and so on). Keep them for as long as the previous app is in use.

## Where the results differ from the previous app

The tests check that statistics, drink levels, drink sizes and insights match. These differences are on purpose:

- **Caffeine and alcohol** are compared with the night after the drinks. The previous app compared them with the night before.
- **Sleep recorded by more than one device** is counted once, from the source with the most detail.
- **Days are local days.** The previous app used UTC in some places, which moved late entries to another day.
- **A trend is shown only if** the typical nights move the same way as the overall line.
- **History is left alone.** Apple Health updates the last 14 nights and fills gaps in the last two years. Older nights that already exist are not recalculated.
