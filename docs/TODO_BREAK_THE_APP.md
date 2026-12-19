# CraveCircle — Break-the-app backlog

> Rolling list of problems a user can hit, found during the 2026-10-25 QA pass.
> **Fixed** items are kept with their landing commit; everything else is a next-up candidate.
> Severity: **P0** = user is lied to or data is lost · **P1** = flow is broken but recoverable ·
> **P2** = polish, edge cases, missing content.

---

## ✅ Fixed in this pass (2026-10-25)

- [x] **[P0] Onboarding fake 92% statistic** — removed. Copy now honestly says we'll shape the feed around picked goals.
- [x] **[P0] Pinterest + Facebook promised but not supported** — removed from onboarding copy and the social icons row. Only Instagram / TikTok / YouTube advertised, matching `ReelURL.isValid`.
- [x] **[P0] Guest Follow lies** — `toggleFollow` now routes guests to the sign-in paywall instead of flipping a local-only pill.
- [x] **[P0] Guest Like / Save lies** — `toggleLikeRecipe` and `toggleSaveRecipe` gated behind `requireRealSessionOrPrompt()`.
- [x] **[P0] Guest Comment silently drops** — `addComment` returns "Sign in to post a comment." and raises the paywall.
- [x] **[P0] Studio "0 Followers" lie** — stat tile removed until the backend exposes a real follower count.
- [x] **[P0] Admin auto-elevation local-only** — now PATCHes `role = admin` to Supabase via `updateMyRole`, so RLS-gated writes line up with the client UI.
- [x] **[P0] Admin auto-elevation misses Google sign-in** — now reads the authenticated JWT's `email` claim via `supabase.currentUserEmail()` so OAuth sign-ins work even when no email was typed into the form.

---

## 🔴 P0 — still open

- [x] **Sample data ships as real published state** — re-checked 2026-12-19: no account is seeded any more (the `samples` lists are unused) and `CircleNotificationItem.withoutSamples` strips demo rows older installs saved. Was: — new accounts open to pre-seeded "Weeknight Dinners · 8" collections and sample notifications. User thinks they already have content they never created. _See `CollectionItem.ownedSamples`, `.sharedSamples`, `CircleNotificationItem.samples`._
- [x] **No draft autosave in the recipe editor** — fixed 2026-12-19: Write from scratch keeps a draft (RecipeWizardDraft), asks Keep/Discard on close, restores with Start over. The edit screen already autosaved.
- [x] **Comments success is faked on server timeout** — re-checked 2026-12-19: `postComment` returns false on a timeout or non-2xx and `addComment` says "Couldn't share that comment. Try again."
- [x] **Likes keyed by local recipe id** — sync keeps the recipe id (upsert on id). 2026-12-19: a refresh no longer flips a heart with a write still waiting, and a refused write is undone (ToggleSetMerge, DebouncedToggleWrites).
- [x] **Follow/unfollow races** — fixed 2026-12-19: taps settle, the final state is sent once, a refused write is undone, a newer tap beats an older reply (DebouncedToggleWrites, tested). Still open: follows are never re-read from the server, so a follow made on another phone doesn't show here.

## 🟠 P1 — broken flows that need UX

> Re-checked against the code 2026-12-19. Owner calls the same day: guests must sign in to like or comment; no onboarding skip; Studio is upload-only. `[x]` fixed (where), `[~]` partly fixed (what's left), `[ ]` open with the reason.

**Onboarding**
- [x] 5 goals = 5 forced explainer cards, no "Skip" button. — gone in the onboarding redesign: goals are one page with a Skip button (`OnboardingView.goalsStep`).
- [x] Back from `goalDetail` jumps to goalsAffirmation instead of previous goal in the cycle. — gone: no goalDetail step; Back steps one page back (`OnboardingView.goBack`).
- [x] No way to exit onboarding other than finishing it. — won't do (owner call 2026-12-19): no "Skip for now"; before sign-in, "I have an account" still skips.
- [x] The 4 captured picks (goals / decisionTime / sources / hearAbout) are written to `@AppStorage` and read by nothing downstream. — goals order the feed, sources pick the how-to (`OnboardingAnswers`); the dead decisionTime / hearAbout storage and the unused `completeOnboarding` were deleted 2026-12-19.
- [x] `deviceOnboarded` is per-device, so a reinstall shows onboarding again; cuisines picked on another device don't restore. — signed-in users go by the server's `onboarded_at`, answers come back from the profile (`hydrateOnboardingAnswersFromProfile`), and since 2026-12-19 answers given before sign-in are sent to an empty profile (`OnboardingAnswers.shouldUpload`, tested).
- [x] Three share-sheet coachmark screens are SF-Symbol mockups, don't match any real screen. — removed in the redesign; the last page shows a short how-to for the habit picked.

**Guest → sign-in migration**
- [x] `carried` only moves recipes owned by the guestId … — every per-account file moves; likes/saves re-sent; guest follows and onboarding answers go to the account (2026-12-19). Guests can no longer like or comment (owner call), so nothing of that kind is left behind.
- [x] Guest paywall triggers at 10 recipes viewed … — reviewed by the owner (2026-10-28): the view wall and guest walls are off (`guestViewLimitEnabled`, `guestRestrictionsEnabled` = false).

**Admin / Creator requests**
- [x] Submitting a creator request → "pending" is local only; no polling for approval. — the status is read from the server on Profile and (2026-12-19) when the + sheet opens; the profile is re-read on every foreground.
- [~] Approval doesn't push a notification to the requester. — in-app "You're a creator!" note; since 2026-12-19 the foreground refresh posts it too. **Open:** a real push needs a server-side send (backend).
- [x] Approval doesn't change `AccountRole` on the device until next `fetchMyProfile` … — the profile is re-read on foreground, and (2026-12-19) every time the + sheet opens.
- [x] "Open Studio" assumes `canPublish` is true, no server round-trip to confirm. — Studio and the + sheet re-read the role on open (2026-12-19); the server's RLS still decides every write. 2026-12-20: `canPublish` had also let guests and unconfirmed accounts into Studio since the guest walls went off (88eebba); now only a creator the team confirmed (or an admin). Guests sign in before requesting; a pending request shows "The CraveCircle team will confirm your ID" (guardrail G12). Guests get 5 free imports, then sign in (`GuestImportAllowance`, tested).

**Notifications bell**
- [x] Bell count = unread + incoming requests; stale requests inflate the badge indefinitely. — 2026-12-19: the dot lights for unread rows or a request not yet seen on the page (`ActivityFeed.bellIsLit`, tested).
- [x] Unliking a recipe doesn't update bundled "You liked X and N others" rows. — 2026-12-19: unliking (or a refused like) takes the dish out, and drops an empty row (`ActivityFeed.unliking`, tested).
- [x] Re-liking in a 30-min window resets `isRead = false` … — 2026-12-19: a seen row is never reopened; a new like starts a new row. Row times now come from `createdAt` (they all said "Just now" forever).
- [x] `bundleLikeNotification` matches by `title == "Liked Recipe"` … — 2026-12-19: rows carry a `kind`; guardrail G8 stops matching rows by title text.
- [x] No swipe-to-delete on individual notifications. — 2026-12-19: long-press › Delete (the page is a scroll view, not a List, so no swipe).
- [x] No "Clear all" / "Mark all read" explicit action. — 2026-12-19: "Clear all" in the toolbar (asks first); leaving the page marks everything read.

**Friends / Circle**
- [ ] Suggested list is only populated from recipe owners in your catalog. New install → empty forever. — the catalog loads on open, so creators appear once it does. **Open (backend):** a real people directory / search endpoint.
- [x] Add-sheet toolbar: guest message … — the Add sheet is username-only now (no Suggested list); a guest gets "Sign in to add a friend." on Send.
- [x] Contacts match is name-contains … — 2026-12-19: whole name, or first + last name (`ContactMatch`, tested).
- [~] Invite from Contacts sends the generic cravecircle.cc link … — 2026-12-19: the invite text names the inviter ("Add me in the app: @handle"). **Open:** a referral link needs website / universal-link work (out of the app-only scope).
- [x] Granted "Limited" contacts selection has no in-app re-pick UI. — 2026-12-19: "Choose more contacts" (system contact-access picker).
- [x] Accept/Decline friend request plays the animation before the backend confirms. — the row only leaves after the server confirms; since 2026-12-19 a refusal shows an alert instead of nothing.
- [ ] Row avatars are initials disks, not real images. — **Open (backend):** profile photos are stored on the phone only, so there's no URL to show.

**Studio**
- [x] "Share a photo" duplicates "Import from photo" … — 2026-12-19 (owner call): it's now photo-first. The dish photo opens the recipe wizard as the cover, on Basics; saving keeps it in Studio › Drafts.
- [x] "Share a video" reads the whole video as `Data` into memory → OOM on a large clip. — 2026-12-19: copied as a file (`VideoFile`); guardrail G9.
- [x] Picked video written to `/tmp/studio-<uuid>.mov` with no cleanup; wrong extension … — 2026-12-19: keeps its own extension, deleted after the import (Studio and the import sheet); G9.
- [x] `importFromVideo(url:)` was built for a reel-server audio file … — the on-device import now takes a picked file itself (transcript, then on-screen text, then frames).
- [x] Studio dismisses before import starts; failures surface nowhere. — import failures show on Home's import banner; since 2026-12-19 a photo/video that can't be opened says so in Studio.
- [x] "Publish a new recipe" … nothing forces `visibility = .everyone` — the wizard sets it when publishing; since 2026-12-19 `publishDraft` does too.
- [x] No "Share a reel link" tile in Studio. — won't do (owner call 2026-12-19): Studio takes only the creator's own photos and videos from the phone, never a link (guardrail G11). Reel links stay in the + sheet's import, private to the importer.

**Recipe detail**
- [x] Comments section is below Nutrition … — 2026-12-19: "Comments · N" in the recipe's ⋯ menu opens them in a sheet.
- [x] Reel rail's bubble-icon count is local … — 2026-12-19: each reel re-reads its thread once it settles on screen.
- [x] "Original" web badge → Safari 404 with no in-app context … — 2026-12-19: opens in an in-app browser over the recipe; Done comes straight back.
- [x] "Follow to Unlock" gate doesn't rebuild after a follow … — the gate reads `canView` in `body`, which follows the observed follow set, so it unlocks on tap.

**Add-a-recipe sheet**
- [x] Grid cell count changes based on role … — always 2 × 2 now; since 2026-12-19 a pending request is the 4th tile ("Creator request sent") instead of a banner over 3 tiles.
- [x] "Import from social media" … no paste shortcut; no live validation — 2026-12-19: Paste button (no clipboard prompt) and a hint while the link isn't a reel link.
- [x] Share Extension still routes any shared video to recipe import … — that's right (owner call 2026-12-19): shared videos and links are imports. Publishing happens only from Studio, from a video the creator uploads; since 2026-12-19 a Studio upload is marked as their own (`Recipe.videoImportSource`) and lands in Drafts. Before, it was marked as an imported reel and could never be published.

## 🟡 P2 — edge cases that break

- [ ] Launch with no internet: `fetchMyProfile` fails → fallback user → onboarding doesn't fire because `deviceOnboarded` is true from a prior session.
- [ ] Delete + reinstall: onboarding fires fresh but existing Supabase account's recipes don't come back.
- [ ] Imported web recipe with a `sourceUrl` whose host is nil → `isWebImportURL` false → shows "Handcrafted Recipe" chip (lies).
- [ ] `ownerUsername` starting with `@@` from a bad import → fuzzy prefix matching produces false positives/negatives everywhere.
- [ ] The "+" FAB visibility: hides on Discover and Circle but still shows on Grocery / Profile / Home — on Profile it says "Add a grocery item" if `tab == .groceries` due to stale `tab` state. — 2026-12-19: hidden on every page pushed from Home (Notifications, Library, See all, Community, Meal plan; guardrail G10) and on Profile. Still check the stale-`tab` copy.

## ⚪ Missing / incomplete

- [ ] Profile Edit → bio + Instagram + TikTok + YouTube + Facebook URL fields (model exists, no UI).
- [ ] Creator profile sheet never shows the creator's socials even if saved.
- [ ] Received-share preview when the recipe isn't local (P1.5 F in `PRIORITIZED_TASKS.md`).
- [ ] Inbound notifications: no "X followed you", "X liked your recipe", "X commented". The bell only shows your own actions.
- [ ] Report a user; block a user.
- [ ] "I don't want to see this" feedback loop in Suggested / Trending.
- [ ] Empty-state for Discover when both suggested feed and library are empty.
- [ ] Pull-to-refresh on the Notifications page.
- [ ] "Mark one as unread" from Notifications.
- [ ] Creator analytics in Studio: views, saves, likes on their own recipes.
- [ ] "Forgot password" + email verification resend on the login screen.
- [ ] Accessibility labels on the FAB, mic button, Studio tiles, reel follow pills.
- [ ] Reduce-motion fallbacks for cat companion, onboarding progress bar, heart-burst.
- [ ] Landscape / iPad layouts.
- [ ] Dark-mode art for the three onboarding coachmarks.

## 🩹 Hygiene

- [ ] `recipes.filter {…}` in `myDrafts` / `myPublished` / `createdRecipes` recomputes per render. Fine today, pain at scale.
- [ ] `/tmp/studio-*.mov` and `/tmp/build.log` artifacts never cleaned.
- [ ] Force-unwrap `URL(string: "https://cravecircle.cc")!` in FriendsScreen.
- [ ] Hardcoded admin email `adityagupta2646@gmail.com` in source — anyone forking inherits it.
- [ ] Device-token upload fires on bootstrap but never retries on failure.
- [ ] Build still has pre-existing warnings in `DesignComponents`, `FlashcardCookScreen`, `SpeechReader` (actor isolation, implicit strong capture, Sendable).

---

## 🧑‍🍳 User journey tests — "cook one real recipe, nothing breaks"

> Think like a real iOS user who installed the app yesterday and wants to make dinner tonight.
> Every step must work smoothly, nothing jarring, no dead ends. Each line is one testable
> moment the user actually passes through. Check them in order on a real device, not the
> simulator, with a real reel from Instagram / TikTok / YouTube / Pinterest.

### Fresh install → first dish
- [ ] Launch cold → onboarding opens on the welcome card within 2s.
- [ ] Finish onboarding → land on Home with Discover feed populated (not an empty state).
- [ ] Browse Discover reel → swipe up 10 times. No stutter, video / image loads before the
      card arrives on screen.
- [ ] Tap a recipe → detail opens in < 500 ms. Hero image, ingredients, directions, nutrition
      all present. No "0 min cook" or "Serves 0" placeholders.
- [ ] Scroll to Comments at the bottom — section renders, previous comments load.
- [ ] Tap "Cook Mode" → directions read full-screen, voice reads first step within 1 s.
- [ ] Hands-free: say "next step" → advances. Say "repeat" → repeats. Say "pause" → stops.
- [ ] Add every ingredient to the Grocery list → open Grocery tab → all there, no dupes.
- [ ] Cross off ingredients → state persists across app relaunch.
- [ ] Rate the recipe when done cooking → the rating lands in the server + bell logs it.

### Save + come back later
- [ ] Save a recipe → open Library → it's there, under Saved.
- [ ] Kill the app (force-quit) → reopen → saved recipe still there, same slot.
- [ ] Open on a different device signed in to the same account → saved recipe shows up.

### Import a reel
- [ ] Open Instagram → share a cooking reel → CraveCircle appears in the share sheet.
- [ ] Tap it → app opens, import banner says "Getting the reel…" within 2 s.
- [ ] Banner progresses: downloading → preparing → transcribing → extracting → "Recipe
      Plated!" within 60 s for a 60 s reel. No silent failure.
- [ ] Tap "View Recipe" → opens the imported recipe with ingredients + directions filled.
- [ ] Repeat with a TikTok link, a YouTube Shorts link, a Pinterest pin — each works.
- [ ] Try an unsupported URL (random blog) → import sheet shows the "Import from web" tile
      instead, which opens the web importer. No disabled button with no explanation.

### Guest flow
- [ ] As a brand-new install, tap "Continue as Guest" on the login screen.
- [ ] Browse Discover, Home, open 10 recipes — nothing walls you.
- [ ] Tap Like → paywall sheet appears with "Sign in to save recipes you love".
- [ ] Tap Follow on a creator → paywall "Sign in to follow creators and build your feed".
- [ ] Tap + → tap Import from photo → paywall "Sign in to import this recipe".
- [ ] Share a reel from Instagram → CraveCircle opens → paywall "You shared a recipe with
      us — we'd love you to keep it. Sign in to add it to your library".
- [ ] Dismiss the paywall → return to the exact spot you were in.
- [ ] Sign up / sign in → the paywall vanishes and everything you were trying works now.
- [ ] Verify: whatever cuisines you picked in onboarding as a guest are still your preferred
      cuisines after sign-in; nothing is lost.

### Multi-user on one phone
- [ ] Sign in as user A → like 3 recipes, follow 2 creators.
- [ ] Sign out → sign in as user B → likes and follows are EMPTY. Not user A's.
- [ ] Sign back in as user A → likes + follows restored.

### Creator flow (manual approval test)
- [ ] As a plain user, tap + → Become a Creator → submit the request.
- [ ] As the founder email, sign in → Admin Requests tab → approve the request.
- [ ] As the original user, pull-to-refresh on Profile → role flips to creator.
- [ ] Open + → Studio opens with Publish / Share a photo / Share a video tiles.
- [ ] Publish a recipe → appears on Discover for other accounts.

### Edge cases a real user will hit
- [ ] Airplane mode mid-import → import banner shows "Import didn't finish" with a Retry.
      Not stuck on a spinner forever.
- [ ] Airplane mode while browsing → cached recipes still open. New Discover doesn't lie
      "No results"; shows "You're offline — showing recipes you already saved".
- [ ] Receive a shared link from a friend while the app is cold → tap the link → app opens
      directly on the recipe, not Home.
- [ ] Rotate device during Cook Mode → voice doesn't stop, text doesn't reflow weird.
- [ ] Headphones in / out mid-voice step → voice continues on the active output, no gap.
- [ ] Lock screen during Cook Mode → voice continues through lock, Now Playing shows the
      recipe title + current step.
- [ ] Low Power Mode → voice + import still work, animations gracefully reduce.
- [ ] Battery hits 1% → the running import flushes to disk, resumes on next launch.
- [ ] 1000 saved recipes → Library scrolls at 60 fps.
- [ ] A recipe with 50 ingredients → ingredients list doesn't push Directions off screen.

---

## ⚡ Load / performance plan — fast imports, split work, no spinning wheels

> "If I share a 10-minute YouTube cooking video to the app, I shouldn't wait 10 minutes to
> see the recipe." The current import pipeline runs serially on one worker. These are the
> breakpoints and the sharding plan.

### What's slow today
- Video transcription runs end-to-end on one server process (homelab laptop). A 10-min reel
  blocks the queue for ~2–3 min.
- Image OCR for photo import also runs on the homelab, single-threaded.
- Recipe extraction (LLM call) blocks the user until the full transcript arrives.
- The suggested-feed refresh pulls the whole catalog with every recipe row, not just the
  cards the user is about to see.

### Sharding plan — divide the work, stream the output

1. **Chunk video audio at the server.** For any clip > 60 s, split into N ~45-second chunks
   with 2-second overlap. Transcribe each chunk in parallel on separate workers; stitch the
   captions by timestamp with overlap dedup. User sees the first chunk's text within 10 s
   instead of waiting for the full clip.
2. **Stream partial recipes to the client.** As each transcript chunk lands, send it to the
   LLM for incremental extraction (ingredients first, directions next, nutrition last).
   Push each piece through the existing `importState` with a new `.partial` case so the
   recipe detail opens as soon as the title + first 3 ingredients are known.
3. **Image OCR on-device for the first pass.** Vision framework runs Latin + CJK text
   detection on the phone with no network round-trip. The server is only called when we
   need the LLM to assemble a recipe from the recognised blocks.
4. **Hedged requests for the Pinterest pin fetch.** Fire the og:image fetch and the direct
   image fetch in parallel; use whichever returns first.
5. **Recipe cards paginated at 20 per page** on Discover, with prefetching for the next 10
   as the user swipes. Nutrition and gallery lazy-load per card as it arrives on screen.
6. **Push the suggested-feed refresh to a Supabase edge function** so the heavy work doesn't
   hit the homelab box, and so each client gets a cached response for ~60 s before the
   worker recomputes.
7. **Durable import queue.** A started import pins to a `imports` table row with `status`.
   If the client disconnects (airplane mode, app killed), the row survives; on next launch
   the client sees the row + resumes polling. Imports never "disappear".
8. **CDN the server media** so the client never re-downloads the audio file for the second
   import of the same reel. Cache by canonical URL + content hash.
9. **Debounce the follow/like/save writes** — collect taps within a 500 ms window, send one
   batched PATCH to Supabase. A rapid tap doesn't race the server.
10. **Pre-warm the detail view** when the user is paused on a Discover card for > 1 s —
    fetch the full recipe + comments before they tap, so detail opens in < 100 ms.

### Think-like-a-user checklist for every performance change
- [ ] First meaningful content on screen < 1 s.
- [ ] Any action that takes > 1 s shows a progress affordance (spinner, bar, or shimmer).
- [ ] Any action that takes > 10 s goes into the background and surfaces as a toast when
      done, so the user isn't trapped on a loading screen.
- [ ] No action loses user input on failure — drafts, imports, comments all persist locally
      and retry.
- [ ] Scroll performance is 60 fps on an iPhone 12 (our minimum target device).

---

## 🍳 Meal Plan — design captured, implementation pending

Full design lives in the vault: [[Projects/CraveCircle/Meal-Plan-Design]].

Highlights:
- Entry point: a **Plan** pill in the recipe-detail action row (not the top chip row), icon `calendar.badge.plus`.
- Picker is one native sheet with Today / Tomorrow / Weekend quick picks + Apple's graphical `DatePicker` + Breakfast/Lunch/Dinner/Snack segmented control + Save button. No typing.
- Chart lives on Profile → Meal Plan: week strip + four slot rows per day + daily macro roll-up + "Add week to grocery".
- Local `UNNotificationRequest` fires 30 min before cook time; tap opens Cook Mode.
- Server: `cravecircle.meal_plan` table, owner-RLS, same pattern as `recipe_saves`.
- Guest gate: raises paywall with the save-copy.
- All free in v1, no Premium gate (owner call).

**Do not implement until the owner says go** — this is here so the next session has the shape.
