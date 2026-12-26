# Speed rules (CraveCircle)

The app comes first: a change that makes opening, scrolling or tapping slower is not done.
Full cross-project version: Obsidian `Punctualities/App-Speed-Rules`.

## Why this file exists

2026-12-26, owner report: "whenever I open the app, it hangs". Causes found:

1. Home waited for a profile call to the server (up to 20 s to renew the sign-in + 15 s).
2. Every recipe photo was decoded at full size (1400 px, ~8 MB) on the main thread and
   re-encoded as JPEG after download, 8 to 10 at once.
3. Network calls used `URLSession.shared` (60 s wait on a quiet server).

## Rules

| Rule | Where | Enforced by |
|---|---|---|
| Open from saved data; check the server after Home shows | `LaunchProfile`, `AppEnvironment.confirmAccountAfterLaunch` | `LaunchProfileTests` |
| Skeleton cards while the first recipes load, never "empty" | `RecipeGridSkeleton`, `isLoadingRecipes` | review |
| Photos: server-sized WebP, ImageIO decode off the main thread, no re-encode, memory-limited caches | `ImagePipeline`, `DecodedPhoto`, `CoverDiskCache` | G31, `ImagePipelineTests` |
| Full-width photos pass `maxPixels: ImagePipeline.fullPixels`; cards use the default | `RecipeCoverImage` | review |
| Every network call has a time limit | `AppNetwork.session` | G32 |
| Independent requests run together (`async let`); one in-flight task per request | `loadAccountData`, `refreshRecipes`, `syncShares` | review |
| Heavy work is `@concurrent` (a plain `nonisolated async` runs on the caller's actor) | everywhere | G13, G17, G19 |
| Lists are lazy (`LazyVGrid` / `LazyVStack` / `List`) | screens | review |
| New queries: select only the columns used; add an index for every filter/sort column | `SupabaseData`, `supabase/` | review |

## How to measure

- Phone by cable, unlocked:
  `xcrun xctrace record --template 'Time Profiler' --instrument 'Hangs' --device <udid> --time-limit 20s --launch -- com.srmist.CraveCircle`
- The Simulator is many times faster than a phone; "fine on Simulator" proves nothing.
- Test on Network Link Conditioner "Very Bad Network" before a release.

## Still to do

- Database indexes: `recipes(owner_id)`, `recipes(updated_at desc)`, `shares(to_user_id, created_at desc)`,
  `shares(from_user_id, created_at desc)`, `notifications(user_id, created_at desc)`.
- Move the 38 starter photos from `api.cravecircle.cc/media` (1400 px JPEG, ~470 KB) to storage so they are resized too.
- `select=*` in 10 calls; MetricKit for real-phone launch and hang numbers; stream the on-device recipe model.
