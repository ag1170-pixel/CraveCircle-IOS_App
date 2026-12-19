#!/usr/bin/env bash
# CraveCircle guardrails: fast checks for mistakes this project has already made once.
#
# Each rule here exists because an agent or a person got it wrong before. When you correct a
# mistake, add a rule here FIRST (so it can't come back), then clean up the old cases, then fix.
# Rules must be cheap (grep, no build) so they run on every commit.
#
# Usage:  scripts/guardrails.sh            check the whole tree (exit 1 if any rule fails)
#         scripts/guardrails.sh --list     print the rules and why they exist
# Hook:   scripts/install-hooks.sh         runs this before every commit
#
# Runs with the bash 3.2 that ships with macOS; no installs needed.

set -u
cd "$(git rev-parse --show-toplevel)" || exit 2

SWIFT_DIRS="AICookBook AICookBookTests CookingWidget ShareExtension"
FAILED=0

rule() { # id, title
    CURRENT="$1"; printf '%-4s %s ... ' "$1" "$2"
}
pass() { echo "ok"; }
fail() { # message, offending lines (not piped: FAILED must survive in this shell)
    echo "FAIL"; echo "     $1"
    printf '%s\n' "$2" | sed '/^$/d; s/^/       /' | head -20
    FAILED=1
}
swift_grep() { # extended regex over app Swift files
    # shellcheck disable=SC2086
    grep -rnE "$1" $SWIFT_DIRS --include='*.swift' 2>/dev/null
}

if [ "${1:-}" = "--list" ]; then
    sed -n '/^# RULES/,/^# END RULES/p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
fi

# RULES
# G1  File headers say "Created by CraveCircle team." -- personal names were removed from every
#     branch on 2026-12-16; templates keep adding them back.
# G2  No `as!` / `try!` in app code -- a crash on bad data. Use `as?` / `try?` or do/catch.
# G3  iOS 27-only calls sit inside `#if compiler(>=6.4)` -- teammates on Xcode 26 could not build
#     at all (2026-12-17). Any file naming iOS 27 must have the guard.
# G4  No secrets in git: Config/Local.xcconfig, .env files, service_role JWTs, Telegram bot
#     tokens, private keys. The anon key is public by design and allowed.
# G5  Swiggy code stays off main: Services/Swiggy, SwiggyConnectSheet, tools/swiggy-bridge and
#     docs/swiggy-fft live only on feat/swiggy-fft (contest entry, 2026-12). Also checked by content
#     (SwiggyAccount, SwiggyCartSync, ShopMode...), since new Swiggy screens get new file names.
# G6  No hard-coded server addresses (tailnet 100.x.x.x or plain http://) in app code -- every
#     call goes through AppConfig so the homelab -> backup -> phone failover works.
#     Concurrency mistakes (e.g. Task.detached capturing a weak self, 2026-12-18) are caught by
#     the compiler: scripts/verify.sh fails on ANY compiler warning, so no grep rule is needed.
# G7  Every test file in AICookBookTests is in the Xcode project -- the test target lists files one
#     by one, so a new test file is silently never compiled or run (2026-12-19).
# END RULES

rule G1 "file headers credit the CraveCircle team"
out=$(swift_grep '^//[[:space:]]+Created by' | grep -v 'Created by CraveCircle team')
if [ -z "$out" ]; then pass; else fail 'Change the header line to: //  Created by CraveCircle team.' "$out"; fi

rule G2 "no as! / try!"
out=$(swift_grep '([^[:alnum:]_]as!|[^[:alnum:]_]try!)[[:space:]]' | grep -v '^[^:]*:[0-9]*:[[:space:]]*//')
if [ -z "$out" ]; then pass; else fail 'Use as? / try? or do-catch.' "$out"; fi

rule G3 "iOS 27 calls are inside #if compiler(>=6.4)"
out=""
for f in $(swift_grep 'iOS 27|introduced: 27' | cut -d: -f1 | sort -u); do
    grep -q 'compiler(>=6.4)' "$f" || out="$out$f"$'\n'
done
if [ -z "$out" ]; then pass; else fail 'Wrap the iOS 27 call in #if compiler(>=6.4) ... #else ... #endif (Xcode 26 must still build).' "$out"; fi

rule G4 "no secrets in tracked files"
out=$(git ls-files | grep -E '(^|/)(Local\.xcconfig|\.env(\..*)?|credentials\.json|.*\.p8|.*\.p12)$' | grep -v '\.example$')
for tok in $(git grep -hoE 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}' -- . | sort -u); do
    payload=$(printf '%s' "$tok" | cut -d. -f2 | tr '_-' '/+')
    while [ $(( ${#payload} % 4 )) -ne 0 ]; do payload="$payload="; done
    if printf '%s' "$payload" | base64 -D 2>/dev/null | grep -q '"role":"service_role"'; then
        out="$out"$'\n'"service_role JWT: $(git grep -l "$tok" -- . | head -1)"
    fi
done
out="$out$(git grep -nE '[0-9]{8,10}:AA[A-Za-z0-9_-]{30,}|-----BEGIN [A-Z ]*PRIVATE KEY-----' -- . | cut -c1-80)"
out=$(printf '%s' "$out" | sed '/^$/d')
if [ -z "$out" ]; then pass; else fail 'Remove it from git (and rotate it). Secrets go in Config/Local.xcconfig, which is gitignored.' "$out"; fi

rule G5 "Swiggy code is not on main"
branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null)
upstream=$(git rev-parse --abbrev-ref '@{u}' 2>/dev/null || true)
pushes_main=$(git config --get "branch.$branch.cc-pushes-to" 2>/dev/null || true)
if [ "$branch" = "main" ] || [ "$upstream" = "origin/main" ] || [ "$pushes_main" = "main" ]; then
    out=$(git ls-files | grep -E '^(AICookBook/Services/Swiggy/|AICookBook/Features/Grocery/SwiggyConnectSheet\.swift|tools/swiggy-bridge/|docs/swiggy-fft/)')
    # By content too: a new Swiggy screen with any file name still uses these types (2026-12-19).
    out="$out$(swift_grep '\b(SwiggyAccount|SwiggyCartSync|SwiggyBridgeClient|ShopMode|InstamartCart[A-Za-z]*|swiggyConnectSheet)\b' | cut -c1-120)"
    if [ -z "$out" ]; then pass; else fail 'This branch publishes to main; Swiggy files belong on feat/swiggy-fft only.' "$out"; fi
else
    echo "skipped (branch $branch does not publish to main)"
fi

rule G6 "no hard-coded server addresses in app code"
out=$(swift_grep '"(https?://)?100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]+\.[0-9]+|"http://[A-Za-z0-9]' | grep -v 'localhost\|127\.0\.0\.1' | grep -v '^AICookBook/App/AppConfig\.swift:')
if [ -z "$out" ]; then pass; else fail 'Use AppConfig (apiBaseURL / backupAPIBaseURLs) so failover keeps working.' "$out"; fi

rule G7 "every test file is part of the test target"
out=""
for f in $(git ls-files 'AICookBookTests/*.swift') $(git ls-files --others --exclude-standard 'AICookBookTests/*.swift'); do
    grep -q "path = $(basename "$f");" AICookBook.xcodeproj/project.pbxproj || out="$out$f"$'\n'
done
if [ -z "$out" ]; then pass; else fail 'Add the file to the AICookBookTests target in Xcode (or put the tests in LogicTests.swift).' "$out"; fi

echo
if [ "$FAILED" -ne 0 ]; then
    echo "guardrails: FAILED. Fix the lines above (see scripts/guardrails.sh --list for why each rule exists)."
    exit 1
fi
echo "guardrails: all passed"
