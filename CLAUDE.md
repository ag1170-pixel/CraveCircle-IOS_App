# CraveCircle: rules for anyone changing this code (people and AI agents)

The app comes first. A change that makes the app slower, flakier or harder to build is not done,
however good the feature is.

## 1. When a mistake is corrected, fix the codebase first

Before (or together with) fixing the one case:

1. **Add a rule** so the mistake can't come back: a check in `scripts/guardrails.sh`, a SwiftLint
   rule in `.swiftlint.yml`, a compiler setting, or a test. Prefer the cheapest one that catches it.
2. **Clean up every old case** of the same mistake in the codebase, not just the one that was reported.
3. **Prove the rule works**: it passes on the cleaned code and fails on a planted bad example.

`scripts/guardrails.sh --list` shows every rule and the mistake that created it.

## 2. Done means verified

- `scripts/verify.sh` must print `VERIFY PASSED`: guardrails, SwiftLint, Python tests, app build
  and unit tests, **zero compiler warnings**, and nothing over 1.5 s to type-check (Xcode 26 fails on those).
- Then look at the change in the iOS Simulator. Tests prove the logic, not what the user sees.
- Never make a check pass by weakening it (deleting a test, silencing a warning, `--no-verify`)
  without saying so and why.

Set up the hooks once per clone: `scripts/install-hooks.sh`
(pre-commit runs the guardrails; pre-push runs `scripts/verify.sh --fast`).

## 3. Things this repo has been bitten by

- **Teammates use Xcode 26.** iOS 27-only calls go inside `#if compiler(>=6.4)`. Big SwiftUI
  `body` blocks get split into smaller computed views.
- **`main` has no Swiggy code.** That lives on `feat/swiggy-fft` only (guardrail G5).
- **Server addresses live in `AppConfig`**, so homelab, backup server and phone fallback keep
  working. No IPs typed into screens.
- **No secrets in git.** `Config/Local.xcconfig` is per-person and gitignored. The Supabase anon
  key is public by design; a service-role key never ships.
- **File headers** say `Created by CraveCircle team.`
- **Concurrency:** don't capture `weak self` in `Task.detached` and touch it later. Do the work
  in the detached task, return the value, and apply it in a main-actor `Task`.

## 3b. Speed (the app hung on open, 2026-12-26). Full rules: `docs/performance.md`

- Open from saved data; never put a network call in front of the first screen.
- Photos go through `ImagePipeline` (server-sized WebP, decoded off the main thread, never
  re-encoded). In a view, `DecodedPhoto`, never `UIImage(data:)` (G31).
- Network calls use `AppNetwork.session`, never `URLSession.shared` (G32).
- Heavy work is `@concurrent`; independent requests run together with `async let`.

## 4. Architecture direction (do new work this way)

- `AppEnvironment.swift` is ~3,400 lines. Every screen that touches it pays type-check time,
  which is why many files take ~0.8 s to compile. New features go in their own store or service
  (like `LibraryLanguage`, `OnDeviceTranslator`), not as more code in `AppEnvironment`.
- Pure logic (parsing, matching, translation rules) goes in plain types with unit tests, so it
  can be tested without the UI.
