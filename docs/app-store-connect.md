# App Store Connect: what to paste (CraveCircle 1.0, launch 10 Jan 2027)

Everything here matches the app as built (privacy manifests, permissions, features). Fill the two
blanks marked **[you]**. Do not list features that are not in the build you upload.

## App information
- **Name:** CraveCircle
- **Subtitle (30):** Reels to recipes, hands-free
- **Category:** Food & Drink (secondary: Lifestyle)
- **Age rating:** answer "None" to everything except **User-generated content: Yes** (comments and
  posts, with report and block). Expect 12+.
- **Support URL:** **[you]** a working page (the current `cravecircle.cc/privacy` redirects to a
  welcome page, so it can't be used as is). Simplest: a GitHub Pages site with Support + Privacy.
- **Privacy Policy URL:** **[you]** same site, `/privacy`, with the in-app policy text.

## Promotional text (170)
Saved a cooking reel and never cooked it? Share it to CraveCircle and get a clean recipe, a grocery
list and a hands-free cook mode in seconds.

## Description
Turn the cooking reels you save into recipes you actually cook.

SHARE A REEL, GET A RECIPE
Share a cooking video from Instagram or YouTube to CraveCircle. The app listens to the video, reads
the text on screen and writes the recipe: ingredients with amounts, and steps in order. Imports
from your photos work too.

YOUR COOKBOOK, IN ONE PLACE
Every recipe you import, save or write lives on your Home: no more digging through saved reels.

COOK HANDS-FREE
Big step cards and voice commands ("Hey Crave, next") so you never touch the screen with messy hands.

SMART GROCERY LIST
Add a recipe's ingredients in one tap. Mark what you always keep at home (salt, haldi, oil) and it
stays off your list.

NUTRITION PER SERVING
Calories, protein, carbs and fat for every recipe, per serving or for the whole dish.

DISCOVER AND SHARE
Find new dishes, follow cooks you like, comment, and post your own twist on a recipe.

Recipes are written automatically from the original video, page or photo. Please check amounts and
allergens before cooking.

## Keywords (100)
recipe,cooking,reels,instagram,grocery list,meal plan,indian food,cook mode,nutrition,recipe saver

## App Privacy (must match PrivacyInfo.xcprivacy)
- Tracking: **No**.
- Data linked to the user, used for **App Functionality**: Email Address, Name, User ID,
  Photos or Videos (comment photos, Studio posts), Other User Content (recipes, comments).
- Product Interaction (which recipes you open or cook): App Functionality **and** Product
  Personalization (orders Suggested for you).
- Not collected: contacts (matched on the phone only), location, health data (diet settings stay on
  the phone), purchases, audio.

## Export compliance
Uses only standard HTTPS. Answer **No** to non-exempt encryption (also set in Info.plist:
`ITSAppUsesNonExemptEncryption = NO`, so uploads won't ask).

## Notes for App Review
- **Sign-in:** demo account **[you]** (email + password). Please create it on the live server
  before submitting; do not rely on Google sign-in or guest mode for review.
- **Try the main feature:** open a cooking reel on Instagram, tap Share, choose CraveCircle.
  The recipe appears on Home (a glowing card while it's being written). Or tap + and paste a
  link. Imports from Photos work without any link.
- **Community safety:** long-press any comment to Report or Block; recipe pages and profiles have
  Report and Block in their menus; Profile > Blocked accounts; community rules are shown before a
  first comment or post. Reports reach the team in the app's admin queue.
- **Content:** recipes are written by on-device Apple Intelligence / speech recognition from the
  video the user shares. The listing description says so ("Recipes are written automatically…");
  allergy and diet clashes are flagged on each recipe (the Check / Tip pill).
- **Account deletion:** Profile > Account > Delete Account removes the account and its data.

## Before you press Submit (checklist)
1. Paid Apple Developer account; bundle id, App Group and signing set for it.
2. Sign in with Apple wired (reminder set for 10 Jan; the button is not real yet).
3. Import server running (link imports need it; it was retired on the homelab on 23 Dec).
4. `blocks` table created on the live database (`supabase/20261225_blocks.sql`).
5. Support + Privacy URLs live.
6. TestFlight with a few friends for 2-3 days; then screenshots from that build.


## Recipe links open the app (do this once the paid Apple Developer account is active)

A free Personal Team can't use Associated Domains, so for now a shared link
(`https://import.cravecircle.cc/recipe/<id>`) opens the web page, which has "Open in CraveCircle".
With the paid team (needed for the App Store anyway):
1. Add to `Config/AICookBook.entitlements`:
   `com.apple.developer.associated-domains` = `applinks:import.cravecircle.cc`
   (the server already serves `/.well-known/apple-app-site-association` for
   `AGCD6X7P8Z.com.srmist.CraveCircle`; update `APP_IDS` in the import server's `.env` if the team id changes).
2. Once the app exists in App Store Connect, set `APP_STORE_ID=<Apple ID>` in
   `~/stacks/cravecircle-import/.env` on the homelab and `docker compose up -d --force-recreate`.
   The link page then shows Apple's app banner and moves people without the app to the App Store.
