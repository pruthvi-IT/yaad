# AGENTS.md

## Build and test
- Static analysis: `flutter analyze`
- Unit & widget tests: `flutter test` (no network, no API key needed)
- Release APK: `flutter build apk --release --dart-define-from-file=dart_defines.json`

## Rules
- Every AI call goes through `AiToolkit` (or `CostMeter` + `RecentCallsLog`). Never add un-metered `http.post` calls to Gemini.
- Never log prompts, answers, note text, or raw exception messages in `RecentCallsLog` or `debugPrint`. Log counts, latencies, token numbers, and labels only.
- Every change to user data (creating tasks, reminders, or saving memories) goes through an explicit Allow confirmation dialog.
- Facts on screen (₹ amounts, due dates, note titles) come from SQLite (`NoteRecord`), never from raw model output.
- Debug screens (`Day22ExamScreen`, `Day24AttackScreen`, `Day2526HealthScreen`) must stay gated behind `if (kDebugMode)`.
