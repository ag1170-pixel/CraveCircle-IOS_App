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
# G8  Rows are never matched by their title text (`.title == "Liked Recipe"`): any future row
#     with that title merged into the like bundle (2026-12-19). Give the row a `kind` and match on
#     that (see ActivityFeed). Only ActivityFeed may read the old title, to upgrade older saves.
# G9  Picked videos go through VideoFile: copied as a file with their own extension. Studio read a
#     whole clip into memory as Data (out of memory on long clips) and saved every clip as .mov
#     (2026-12-19). No ".mov" names typed in, and any screen picking `.videos` uses VideoFile.
# G10 The + button stays off pages pushed from Home: it floated over Notifications, Library and
#     See all (2026-12-19). Each `navigationDestination` binding in HomeScreen (Discover) and
#     LibraryHomeScreen (Home, 2026-12-25) must be listed in `showsPushedPage`, which hides it.
# G11 Studio publishes only the creator's own media picked from their phone: no link field, paste
#     or link import in Studio (owner call 2026-12-19: a pasted reel is someone else's content).
#     Link imports belong in the + sheet, and stay private to the importer.
# G12 Studio is only for creators the CraveCircle team confirmed: `canPublish` never lets a guest
#     in. Turning guest walls off (88eebba) also opened Studio to guests and unconfirmed accounts
#     through `guestHasFullAccess` (found 2026-12-19).
# G13 Import work never runs on the main thread: every `static func ... async` in RecipeImport and
#     OnDeviceTranslator is `@concurrent`. SWIFT_APPROACHABLE_CONCURRENCY runs a plain async function
#     on its caller's thread, so imports froze the screen for seconds (2026-12-21).
# G14 Food names are checked in English: allergy, diet, search and cuisine checks read
#     `linesForChecks`, never the lines on screen. In Hindi "contains peanuts" silently vanished
#     (2026-12-21).
# G15 Database files write to `cravecircle.*`, where the app's tables live. `public.recipes` is not
#     what the app reads, so a fix there changes nothing people see (2026-12-21).
# G16 Tapping a notification never uses the `async` delegate method: it answers iOS from a background
#     thread and the app crashes (crash report, 2026-12-20).
# G17 The recipe feed is read in the background: every SupabaseData function that decodes recipes is
#     `@concurrent`. On the main thread each shared link froze the screen (2026-12-21).
# G18 "Is an import running?" is `importState.isBusy`, never `!= .idle`: a finished import's message
#     counted as running, so the next shared link was dropped without a word (2026-12-21).
# G19 AppEnvironment never loads an AI model: it lives on the main thread, and reading a caption's
#     language there froze the screen after a share (2026-12-21).
# G20 Search never shows people you blocked: Discover search read every recipe directly, so a
#     blocked creator's dish still came up (found 2026-12-25). Search reads `visibleRecipes`.
# G21 App Store must-haves stay in place (2026-12-25): every bundle (app, Share Extension, widget)
#     ships a PrivacyInfo.xcprivacy, and the app answers the export question in its Info.plist
#     (ITSAppUsesNonExemptEncryption). Missing either gets the upload flagged.
# G22 The kitchen cat is off unless turned on (owner call 2026-12-25). Its default was written
#     `true` in three files; now every screen reads KitchenCat.key / KitchenCat.onByDefault.
# G23 Counts read right: the cards said "1 servings" (2026-12-25). Say it with
#     Recipe.servingsLabel(_:), never "\(n) servings" by hand.
# G24 Reports, feedback and recipe requests failed for everyone (2026-12-25): their tables had
#     row rules but no GRANT to authenticated, so Postgres refused before the rules ran. Every
#     table with a policy in supabase/ must also grant it to signed-in users.
# G25 One Report for a recipe (owner call 2026-12-25): "Report recipe" and "Report Issue" sat side
#     by side doing one job. Recipe reports go through ReportIssueSheet (RecipeReportReason),
#     never the comment/account report dialog.
# G26 A logged-out caller could delete any account (2026-12-25): admin_delete_user checked
#     `caller_role <> 'admin'`, which is NULL, not true, when there is no profile. Write
#     `IS DISTINCT FROM 'admin'` or `coalesce(caller_role, '') <> 'admin'`.
# G27 Import results look like iOS (owner call 2026-12-25): the custom "Recipe Plated! · View
#     Recipe" capsule at the top looked off. Ready = system notification + Home badge; problems =
#     a standard alert (ImportOutcome). No custom import banner.
# G28 Long-press menus offer only what a tap can't (owner call 2026-12-25): "View Recipe",
#     "View Details" and "Open …" repeated the tap.
# G29 Nothing builds as a teammate's app (owner call 2026-12-25): a build without Local.xcconfig
#     came out as com.anassyed.cravecircle with Anas's App Group. The default id is the owner's;
#     the App Group and link names follow CRAVE_BUNDLE_ID. No com.anassyed in app config or code.
# G30 The database pass lasts an hour and was renewed in two places only: after an hour likes undid
#     themselves and feeds came back empty (2026-12-25). SupabaseData reaches the network only
#     through send(), which renews the pass and retries a 401 once.
# G31 The app hung on open (2026-12-26): every recipe photo was decoded at full size
#     (1400 px, ~8 MB) with UIImage(data:) on the main thread, then re-encoded as JPEG, 8 to 10
#     at once. Photos go through ImagePipeline: the server sends the size the screen needs,
#     decode happens off the main thread at that size, and nothing is re-encoded.
#     Inside a view use DecodedPhoto; elsewhere ImagePipeline.decode / isImage.
# G32 URLSession.shared waits 60 s on a server that went quiet, which looks like a hung app on a
#     weak network (2026-12-26). The app uses AppNetwork.session (20 s quiet limit).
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

rule G8 "rows are matched by kind, not by title text"
out=$(swift_grep '\.title == "' | grep -v '^AICookBook/Services/Notifications/ActivityFeed.swift:')
if [ -z "$out" ]; then pass; else fail 'Match on a stable field (a kind or id), not the title shown to people.' "$out"; fi

rule G9 "picked videos are copied as files (VideoFile)"
out=$(swift_grep '\.mov"'); [ -n "$out" ] && out="$out"$'\n'
for f in $(grep -rlE 'matching: \.videos' AICookBook --include='*.swift'); do
    grep -q 'VideoFile' "$f" || out="$out$f: picks .videos without VideoFile"$'\n'
done
if [ -z "$out" ]; then pass; else fail 'Load picked videos with loadTransferable(type: VideoFile.self); keep the file extension.' "$out"; fi

rule G10 "pages pushed from Home and Discover hide the + button"
out=""
for home in AICookBook/Features/Home/HomeScreen.swift AICookBook/Features/Home/LibraryHomeScreen.swift; do
    pushed=$(sed -n '/var showsPushedPage: Bool {/,/^    }/p' "$home")
    for b in $(grep -oE 'navigationDestination\((isPresented|item): \$[A-Za-z]+' "$home" | sed 's/.*\$//'); do
        printf '%s' "$pushed" | grep -qw "$b" || out="$out$home: $b is pushed but not in showsPushedPage"$'\n'
    done
done
if [ -z "$out" ]; then pass; else fail 'Add the binding to showsPushedPage in that file.' "$out"; fi

rule G11 "Studio never imports from a link"
out=$(grep -nE 'TextField|PasteButton|UIPasteboard|startImport\(|importFromSharedURL|reelLink' AICookBook/Features/Profile/StudioScreen.swift)
if [ -z "$out" ]; then pass; else fail 'Studio takes only photos and videos from the phone. Put link imports in the + sheet.' "$out"; fi

rule G12 "Studio needs a confirmed creator, never guest access"
out=$(grep -nE 'var canPublish: Bool.*(guestHasFullAccess|guestRestrictionsEnabled|isGuest \|\|)' AICookBook/App/AppEnvironment.swift)
if [ -z "$out" ]; then pass; else fail 'canPublish must come from the approved role only (creator / admin).' "$out"; fi

rule G13 "import work stays off the main thread (@concurrent)"
out=$(awk '
    FNR == 1 { prev = ""; sig = "" }
    sig == "" && /^[[:space:]]*(private )?static func / { ok = (prev ~ /@concurrent/ || $0 ~ /@concurrent/); at = FILENAME ":" FNR; sig = $0; open = 1; first = $0 }
    sig != "" && !open { sig = sig $0 }
    sig != "" { open = 0
        if (sig ~ /\{/) { head = sig; sub(/\{.*/, "", head); if (head ~ /\)[[:space:]]*async/ && !ok) print at ": " first; sig = "" } }
    { prev = $0 }
' AICookBook/Services/RecipeImport/*.swift AICookBook/Services/Translation/OnDeviceTranslator.swift)
if [ -z "$out" ]; then pass; else fail 'Put @concurrent on the line above, so the work runs in the background.' "$out"; fi

rule G14 "allergy, diet and search checks read English food names"
out=$(grep -nE '\.ingredients\.(flatMap|contains|map).*(lowercased|joined|normalized)' AICookBook/Models/HealthProfile.swift \
    AICookBook/Models/RecipeMemo.swift AICookBook/Services/Recipes/*.swift AICookBook/App/AppEnvironment.swift)
if [ -z "$out" ]; then pass; else fail 'Use recipe.linesForChecks (English lines plus the ones on screen).' "$out"; fi

rule G15 "database files use the cravecircle schema"
out=$(grep -nE '\b(update|into|from|table|on)[[:space:]]+(if (not )?exists[[:space:]]+)?public\.(recipes|profiles|comments|shares|likes|saves|follows)\b' supabase/*.sql)
if [ -z "$out" ]; then pass; else fail 'Write cravecircle.<table>, not public.<table>.' "$out"; fi

rule G16 "notification taps answer on the main thread"
out=$(awk 'FNR == 1 { at = "" }
    /didReceive response: UNNotificationResponse/ { at = FILENAME ":" FNR; sig = "" }
    at != "" { sig = sig $0; if ($0 ~ /\{/) { sub(/\{.*/, "", sig); if (sig ~ /async/) print at; at = "" } }' $(git ls-files 'AICookBook/*.swift'))
if [ -z "$out" ]; then pass; else fail 'Use didReceive:withCompletionHandler: and call the handler on the main queue.' "$out"; fi

rule G17 "the recipe feed is read in the background"
out=$(awk '/^[[:space:]]*(private )?func / { ok = (prev ~ /@concurrent/); at = FNR; first = $0 }
    /SupabaseRecipeDecoder\.decode/ && !ok { print FILENAME ":" at ": " first }
    { prev = $0 }' AICookBook/Services/Networking/SupabaseData.swift)
if [ -z "$out" ]; then pass; else fail 'Put @concurrent on the line above the function.' "$out"; fi

rule G18 "a finished import never blocks the next link"
out=$(grep -nE 'importState (!=|==) \.idle' AICookBook/App/AppEnvironment.swift | grep -v 'importState\.is\(Failed\|Done\)')
if [ -z "$out" ]; then pass; else fail 'Use importState.isBusy.' "$out"; fi

rule G19 "AI models never load on the main thread"
out=$(grep -nE '(NLLanguageRecognizer|NLTagger|NLTokenizer|LanguageModelSession|VNImageRequestHandler)\(' AICookBook/App/*.swift)
if [ -z "$out" ]; then pass; else fail 'Move it to a service, in a @concurrent function.' "$out"; fi

rule G20 "search never shows people you blocked"
out=$(grep -rnE 'RecipeSearch\.search\(environment\.recipes' AICookBook/Features)
if [ -z "$out" ]; then pass; else fail 'Search visibleRecipes (blocked creators filtered out), not environment.recipes.' "$out"; fi

rule G21 "every bundle has a privacy manifest; the export answer is set"
out=""
for dir in AICookBook ShareExtension CookingWidget; do
    [ -f "$dir/PrivacyInfo.xcprivacy" ] || out="$out$dir/PrivacyInfo.xcprivacy is missing"$'\n'
done
grep -q "ITSAppUsesNonExemptEncryption" Config/AICookBook-Info.plist || out="${out}Config/AICookBook-Info.plist has no ITSAppUsesNonExemptEncryption"$'\n'
if [ -z "$out" ]; then pass; else fail 'Put the privacy manifest back (and list it in the target), and keep the export answer.' "$out"; fi

rule G22 "the kitchen cat's default lives in one place (off)"
out=$(swift_grep '"kitchen_cat_enabled"' | grep -v 'KitchenCatSetting.swift')
grep -q 'onByDefault = false' AICookBook/Features/Home/KitchenCatSetting.swift || out="${out}KitchenCatSetting.swift: onByDefault must be false"
if [ -z "$out" ]; then pass; else fail 'Read KitchenCat.key / KitchenCat.onByDefault; keep the cat off by default.' "$out"; fi

rule G23 "servings are counted with Recipe.servingsLabel"
out=$(swift_grep '\\\([^)]*\) servings"' | grep -v 'Models/Models.swift')
if [ -z "$out" ]; then pass; else fail 'Use Recipe.servingsLabel(n): "1 serving", "4 servings".' "$out"; fi

rule G24 "tables with access rules are granted to signed-in users"
out=""
for t in $(grep -hioE 'create policy .* on (only )?cravecircle\.[a-z_]+' supabase/*.sql | grep -oiE 'cravecircle\.[a-z_]+$' | tr 'A-Z' 'a-z' | sort -u); do
    grep -hiqE "grant [a-z, ]+ on (table )?${t}([ ,;]|$).*to .*authenticated" supabase/*.sql || out="${out}${t}
"
done
out=$(printf '%s' "$out" | sed '/^$/d')
if [ -z "$out" ]; then pass; else fail 'Add: grant <select, insert, ...> on <table> to authenticated; (the policy still picks the rows).' "$out"; fi

rule G25 "a recipe has one Report (ReportIssueSheet)"
out=$(swift_grep 'CommunityRequest\(kind: \.report, target: \.recipe|Label\("Report (recipe|Issue)"')
if [ -z "$out" ]; then pass; else fail 'Open ReportIssueSheet; its reasons include the community ones (RecipeReportReason).' "$out"; fi

rule G26 "SQL admin checks don't let a missing role through"
out=$(grep -nE "<>[[:space:]]*'(admin|creator)'" supabase/*.sql | grep -viE "coalesce\(" | grep -vE "^[^:]+:[0-9]+:[[:space:]]*--")
if [ -z "$out" ]; then pass; else fail "Use IS DISTINCT FROM 'admin' (NULL <> 'admin' is not true)." "$out"; fi

rule G27 "import results use iOS's own notification, badge and alert"
out=$(swift_grep 'struct ImportToast|"Recipe Plated')
if [ -z "$out" ]; then pass; else fail 'Tell import results with ImportOutcome (notification, Home badge, alert).' "$out"; fi

rule G28 "long-press menus don't repeat the tap"
out=$(swift_grep 'Label\("(View Recipe|View Details|Open \\\()')
if [ -z "$out" ]; then pass; else fail 'A tap already opens it: leave Open/View out of the menu.' "$out"; fi

rule G29 "no teammate's app id in the app's config or code"
out=$(git grep -n "com\.anassyed" -- 'AICookBook/*' 'ShareExtension/*' 'CookingWidget/*' 'Config/*' ':!Config/Local.xcconfig.example' 2>/dev/null)
if [ -z "$out" ]; then pass; else fail 'Use $(CRAVE_BUNDLE_ID) / $(CRAVE_APP_GROUP) (Config/Signing.xcconfig); teammates set theirs in Local.xcconfig.' "$out"; fi

rule G30 "database calls renew the sign-in (SupabaseData.send)"
out=$(grep -nE "URLSession\.shared|AppNetwork\.session" AICookBook/Services/Networking/SupabaseData.swift | awk -F: 'NR>2 {print}')
if [ -z "$out" ]; then pass; else fail 'Call send(req), not the session directly, so the pass is renewed.' "$out"; fi

rule G31 "photos are decoded off the main thread at size (ImagePipeline)"
out=$(swift_grep 'UIImage\(data:' | grep -v '^AICookBook/Services/Images/ImagePipeline\.swift:' | grep -v '^[^:]*:[0-9]*:[[:space:]]*//')
if [ -z "$out" ]; then pass; else fail 'Use DecodedPhoto in a view, ImagePipeline.decode / isImage elsewhere.' "$out"; fi

rule G32 "network calls use AppNetwork.session (time limits)"
out=$(swift_grep 'URLSession\.shared' | grep -v '^[^:]*:[0-9]*:[[:space:]]*//')
if [ -z "$out" ]; then pass; else fail 'Use AppNetwork.session, which gives up on a quiet server after 20 s.' "$out"; fi

echo
if [ "$FAILED" -ne 0 ]; then
    echo "guardrails: FAILED. Fix the lines above (see scripts/guardrails.sh --list for why each rule exists)."
    exit 1
fi
echo "guardrails: all passed"
