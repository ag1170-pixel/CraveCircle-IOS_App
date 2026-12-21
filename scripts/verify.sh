#!/usr/bin/env bash
# CraveCircle verify: the one command that says a change is done.
#
# A change is not finished until this prints "VERIFY PASSED". It runs, in order:
#   1. scripts/guardrails.sh        known mistakes (seconds)
#   2. SwiftLint                    style + safety rules in .swiftlint.yml (skipped with a note if not installed)
#   3. Python tests                 translator, backup server, Swiggy bridge (when on that branch)
#   4. App build + unit tests       and the build must have ZERO compiler warnings, and no
#                                   expression may take over 1.5 s to type-check (Xcode 26 gives up
#                                   on those with "unable to type-check this expression").
#                                   1-1.5 s is printed as a watch list but does not fail: the same
#                                   code measured 781 ms and 1002 ms on two runs (2026-12-19), because
#                                   touching the 3,400-line AppEnvironment costs ~0.8 s by itself.
#
# Usage:  scripts/verify.sh                 everything
#         scripts/verify.sh --fast          steps 1-3 only (no Xcode build)
# Env:    CC_DEST   xcodebuild destination  (default: platform=iOS Simulator,name=iPhone 17)
#
# After it passes, still look at the change on the Simulator: tests prove logic, not what the user sees.

set -u
cd "$(git rev-parse --show-toplevel)" || exit 2
ROOT=$(pwd)
FAST=0; [ "${1:-}" = "--fast" ] && FAST=1
DEST=${CC_DEST:-"platform=iOS Simulator,name=iPhone 17"}
TYPECHECK_WATCH_MS=1000   # reported
TYPECHECK_LIMIT_MS=1500   # fails
# Seed-data files are giant literals, not logic; their type-check time is expected.
TYPECHECK_EXEMPT='AICookBook/Models/(SampleRecipes|FoodComRecipes)\.swift'
LOG_DIR=${TMPDIR:-/tmp}/cravecircle-verify; mkdir -p "$LOG_DIR"
DD="$HOME/Library/Developer/Xcode/DerivedData/CraveCircle-verify-$(printf '%s' "$ROOT" | shasum | cut -c1-8)"
RESULTS=""; FAILED=0

step() { printf '\n=== %s ===\n' "$1"; }
record() { # name, status
    RESULTS="$RESULTS$(printf '%-28s %s' "$1" "$2")"$'\n'
    # "FAIL (...details)" counts too: an exact match let a broken build print VERIFY PASSED (2026-12-21).
    case "$2" in FAIL*) FAILED=1 ;; esac
}

step "1. Guardrails"
if scripts/guardrails.sh; then record "guardrails" "ok"; else record "guardrails" "FAIL"; fi

step "2. SwiftLint"
if command -v swiftlint >/dev/null 2>&1; then
    # Errors fail; warnings are the known size backlog (see .swiftlint.yml).
    if swiftlint lint --quiet --reporter emoji > "$LOG_DIR/swiftlint.log" 2>&1; then
        record "swiftlint" "ok ($(grep -c 'warning' "$LOG_DIR/swiftlint.log") warnings)"
    else
        grep -E 'error' "$LOG_DIR/swiftlint.log" | head -20
        record "swiftlint" "FAIL"
    fi
else
    echo "SwiftLint is not installed; skipped. Install it to enforce .swiftlint.yml."
    record "swiftlint" "skipped (not installed)"
fi

step "3. Python tests"
for suite in tools/translator tools/backup-server tools/swiggy-bridge; do
    [ -d "$suite" ] || continue
    ls "$suite"/test_*.py >/dev/null 2>&1 || continue
    if (cd "$suite" && python3 -m unittest -q 2> "$LOG_DIR/py-$(basename "$suite").log"); then
        record "$suite" "ok ($(grep -oE 'Ran [0-9]+ tests' "$LOG_DIR/py-$(basename "$suite").log"))"
    else
        tail -20 "$LOG_DIR/py-$(basename "$suite").log"
        record "$suite" "FAIL"
    fi
done

if [ "$FAST" -eq 0 ]; then
    step "4. App build + unit tests ($DEST)"
    LOG="$LOG_DIR/xcodebuild.log"
    xcodebuild test -project AICookBook.xcodeproj -scheme AICookBook -destination "$DEST" \
        -derivedDataPath "$DD" \
        OTHER_SWIFT_FLAGS='$(inherited) -Xfrontend -warn-long-expression-type-checking='"$TYPECHECK_WATCH_MS"' -Xfrontend -warn-long-function-bodies='"$TYPECHECK_WATCH_MS" \
        > "$LOG" 2>&1
    status=$?
    tests=$(grep -oE 'Executed [0-9]+ tests, with [0-9]+ failures' "$LOG" | tail -1)
    if [ $status -eq 0 ] && grep -q '\*\* TEST SUCCEEDED \*\*' "$LOG"; then
        record "app tests" "ok ($tests)"
    else
        grep -E ' error:|failed|FAILED' "$LOG" | sort -u | head -20
        record "app tests" "FAIL ($tests; log: $LOG)"
    fi
    # Our own warnings only (not Apple's or packages'), one line per place.
    warnings=$(grep -E '^/.*: warning: ' "$LOG" | sed "s#^$ROOT/##" | grep -E '^(AICookBook|AICookBookTests|CookingWidget|ShareExtension)/' | sort -u)
    slow=$(printf '%s\n' "$warnings" | grep -E 'to type-check \(limit' | grep -vE "^$TYPECHECK_EXEMPT" )
    other=$(printf '%s\n' "$warnings" | grep -vE 'to type-check \(limit' | sed '/^$/d')
    if [ -z "$other" ]; then record "compiler warnings" "ok (0)"; else
        echo "Compiler warnings (each one must be fixed, not hidden):"; printf '%s\n' "$other" | sed 's/^/  /'
        record "compiler warnings" "FAIL ($(printf '%s\n' "$other" | wc -l | tr -d ' '))"
    fi
    over=$(printf '%s\n' "$slow" | awk -v lim="$TYPECHECK_LIMIT_MS" 'match($0,/took [0-9]+ms/){ms=substr($0,RSTART+5,RLENGTH-7)+0; if (ms>lim) print}')
    watch=$(printf '%s\n' "$slow" | awk -v lim="$TYPECHECK_LIMIT_MS" 'match($0,/took [0-9]+ms/){ms=substr($0,RSTART+5,RLENGTH-7)+0; if (ms<=lim) print}')
    if [ -n "$watch" ]; then
        echo "Watch list, ${TYPECHECK_WATCH_MS}-${TYPECHECK_LIMIT_MS} ms to type-check (not failing; split these when you touch them):"
        printf '%s\n' "$watch" | sed 's/^/  /'
    fi
    if [ -z "$over" ]; then record "type-check under ${TYPECHECK_LIMIT_MS}ms" "ok ($(printf '%s\n' "$watch" | sed '/^$/d' | wc -l | tr -d ' ') on watch list)"; else
        echo "Slow to type-check (split the view or add type annotations):"; printf '%s\n' "$over" | sed 's/^/  /'
        record "type-check under ${TYPECHECK_LIMIT_MS}ms" "FAIL"
    fi
fi

printf '\n=== Summary ===\n%s' "$RESULTS"
if [ "$FAILED" -ne 0 ]; then echo "VERIFY FAILED"; exit 1; fi
echo "VERIFY PASSED"
[ "$FAST" -eq 1 ] && echo "(fast mode: the app was not built; run scripts/verify.sh before calling it done)"
exit 0
