# CraveCircle: final review prep

Written from the code at `d226dd8` (2026-12-21). Every answer names a file you can open while you talk.
Line numbers move as code changes; search for the name if one is off.

## 1. The app in 30 seconds

> "CraveCircle turns a cooking reel, photo or website into a clean recipe you can cook from, hands-free. It's a
> SwiftUI app for iOS 26.4 and later. One observable object, `AppEnvironment`, holds the shared state and every
> screen reads from it. The phone does the heavy work: listening, reading text, building the recipe, nutrition.
> The backend does what has to be shared: accounts, community recipes, likes, comments, follows. The library is
> saved on the phone first, so it still opens without internet."

## 2. State: who owns the data?

Ask one question each time: **who owns this value?**

| Tool | Meaning | Real example in our app |
|---|---|---|
| `@State` | This view owns it. Changing it redraws the view. | `HomeScreen.swift:62` `query`, the text in the search box |
| `@Binding` | Someone else owns it. I can read **and change** it. | `AddRecipeSheet.swift:36` `showing`: the sheet closes itself by setting its parent's value to false |
| `@Observable` | A class SwiftUI can watch. | `AppEnvironment.swift:35` |
| `@Environment` | Read something placed higher in the view tree, without passing it through every screen. | `@Environment(AppEnvironment.self)`, used in about 75 places |
| `@Bindable` | Makes `$` bindings to the properties of an `@Observable` object. | `HealthScreens.swift:80`, for `$env.healthProfile.allergens` |
| `@AppStorage` | A small setting saved in UserDefaults that also redraws the view. | `HomeScreen.swift:64`, recent searches |
| `@FocusState` | Which text field has the keyboard. | `HomeScreen.swift:74` |

**How it all starts** (`AICookBookApp.swift`):

```swift
@State private var environment = AppEnvironment()   // line 157: the app owns it, created once
RootView().environment(environment)                 // line 173: shared with every screen below
```

```swift
@Environment(AppEnvironment.self) private var environment   // any screen: read it
```

**The difference people get asked most**

- `@State` vs `@Binding`: owner vs borrower. `$showing` passes the binding, `showing` passes only the value.
- `@Binding` vs `@Bindable`: `@Binding` is a link to **one value**. `@Bindable` lets you make links to **the properties
  of an observable object**.
- `@Environment(AppEnvironment.self)` vs `@Environment(\.dismiss)`: the first is **our** object, the second is a value
  **Apple** provides (close this screen, reduce motion, text size).
- Why not `ObservableObject`, `@StateObject`, `@Published`? That is the older system. We use `@Observable` everywhere
  and have none of the old ones. With `ObservableObject`, any published change redraws every screen watching the object.
  With `@Observable`, a screen redraws only when a property **it actually read** changes.

## 3. SwiftData and "context": we don't use it

Don't guess here. Say it plainly:

> "We don't use SwiftData or Core Data, so there is no `ModelContext`, `@Model` or `@Query` in the app. Our models are
> Codable structs. They're saved as JSON files on the phone and synced with a Postgres database on the server."

**If they ask what a model context is:** in SwiftData, `ModelContext` is the workspace where you insert, change and
delete `@Model` objects before they're saved. `@Query` reads them into a view and keeps it up to date.

**If they ask why not:** the same recipe has to travel between the app, a JSON file and the server, and one Codable
struct does all three. SwiftData would mean a second set of classes and code to convert between them.

**The honest trade-off:** a JSON file is rewritten whole on each save and can't be searched like a database. That's fine
for hundreds of recipes. For many thousands, SwiftData or SQLite would be the better choice.

**What we have instead:** `LocalStore.swift` writes the files to Application Support, on a background queue, with the
user's id in the file name so two accounts on one phone never mix.

## 4. Navigation

| What | How | Where |
|---|---|---|
| Which big screen shows (onboarding, login, app) | `if / else` on `appState` | `RootView.swift`, around line 60 |
| The 4 tabs | `TabView(selection: $tab)` with the `AppTab` enum | `RootView.swift:466` |
| Push a page (Meal plan, Notifications) | `NavigationStack` + `.navigationDestination(isPresented:)` | `HomeScreen.swift:185` |
| Push using a value (Library filter) | `.navigationDestination(item:)` | `HomeScreen.swift:190` |
| Open a recipe | `selectedRecipe` in `AppEnvironment` is set, and the stack reacts | `RootView.swift:529` |
| Short tasks | `.sheet` and `.fullScreenCover` | `AddRecipeSheet.swift` |
| Links and widgets | `.onOpenURL`, for `cravecircle://` | `AICookBookApp.swift:175` |

> "Navigation is driven by state. I don't tell the app to push a screen. I change a value, and SwiftUI shows the right
> screen. That's why a recipe can open from Home, Discover, a notification or a link through the same function,
> `selectRecipe`."

## 5. Frontend or backend?

**Only on the phone (no backend)**

| Feature | Where |
|---|---|
| Listening to a reel's audio | `OnDeviceTranscriber.swift` (Speech) |
| Reading text in photos and video | `PhotoTextOCR.swift`, `VideoTextOCR.swift` (Vision) |
| Building the recipe | `RecipeExtractor.swift` (Apple's on-device model, or our own rules) |
| Reading a recipe from a website | `WebRecipe.swift` |
| Nutrition | `Nutrition.swift`, `FoodTable.swift` |
| Search and filters | `RecipeSearch.swift` |
| Allergies and diet | `HealthProfile.swift`: health answers stay on the phone |
| Cook mode, voice, timers | `Features/CookMode`, `Services/Voice` |

**Needs the backend**

| Feature | Server |
|---|---|
| Sign in, sign up | Supabase Auth |
| Community recipes, profiles, follows, likes, saves, comments, friends, shares | Supabase database |
| Shared recipe covers and comment photos | Supabase Storage |
| Creator approval | Database function `decide_creator_request` |
| Downloading a reel from its link | Import server |
| Translating a recipe | Import server first, then the phone's own translator for six languages |

**Both:** importing a reel link. The server only fetches the reel's media. The phone listens, reads and builds the recipe.

**Without internet:** saved recipes, cook mode, nutrition and the grocery list work. Signing in, new community recipes
and link imports don't.

## 6. Where the backend is connected

```
SwiftUI screen
   -> AppEnvironment            decides what to do, changes the state
        -> SupabaseData         database   (db.cravecircle.cc)
        -> SupabaseAuthClient   sign in    (db.cravecircle.cc)
        -> APIClient            import and translate (import.cravecircle.cc, then the backup server)
        -> LocalStore           JSON files on the phone
```

- **One place for addresses:** `AppConfig.swift`. No screen contains a server address.
- **No Supabase SDK:** we send normal HTTPS requests with `URLSession`. Every database request is built in
  `SupabaseData.swift:49`. It adds the public key, the user's token and our schema, `cravecircle`.
- **Servers:** both run on our homelab, behind Cloudflare. The database is Postgres, and Supabase turns its tables into
  a web API. The import server is written in Python with FastAPI (`whisper-transcriber/`).
- **Login token:** kept in the **Keychain** (`TokenStore.swift`), not UserDefaults, because the Keychain is encrypted.
  When it expires, `APIClient` asks for a new one and tries again.

## 7. Reads: why they matter

They may mean either of these. Know both.

**A. Reads in SwiftUI.** While `body` runs, `@Observable` notes which properties the view reads. Only a change to one of
those redraws it. So reading less in a big view keeps scrolling smooth. Real example: `TabSwipeStore` in `RootView.swift`
is a plain object, because keeping scroll positions in `@State` rebuilt Home on every frame.

**B. Reads from the database.** Who may read a row is decided **by the database**, with Row Level Security (RLS), not by
the app. The rules are in `supabase/cravecircle_schema.sql:212`:

- a recipe for everyone: anyone can read it
- a followers-only recipe: the owner and followers can
- a recipe shared with you: you can
- writing: only your own rows (`owner_id = auth.uid()`)

> "The key inside the app is public, and that's by design. The security is in the database rules. Even if someone copied
> the key and called the server directly, they'd get only what the rules allow."

## 8. Follow one tap: liking a recipe

Practise this one. It shows state, UI and backend together. Start at `AppEnvironment.swift:3069`, `toggleLikeRecipe`.

1. The heart button calls `environment.toggleLikeRecipe(id:)`.
2. A guest is asked to sign in, and it stops there.
3. The id goes into `likedRecipeIds`. The heart fills **at once**, because the view read that property.
4. It's saved on the phone.
5. `DebouncedToggleWrites` waits 400 ms, so five quick taps send one request.
6. `SupabaseData` sends it to `recipe_likes`, and the database checks that the user is really you.
7. If the server refuses, the heart goes back.

> "That's called an optimistic update: show the result first, then confirm it with the server."

## 9. Follow one import: a reel link

`startImport` (line 2084), then `_importFromVideo` (line 2675), both in `AppEnvironment.swift`:

link → server downloads the audio → phone listens → reads on-screen text if needed → builds the recipe in English →
`RecipeFinish` removes anything blank → translated to the user's language → saved in the library → nutrition is
calculated from the English ingredients.

`importState` changes at each step. The progress banner and the Dynamic Island both follow it.

## 10. The Apple foundations we use

| Framework | For |
|---|---|
| SwiftUI, Observation | All screens and state |
| Foundation (`URLSession`, `Codable`, `FileManager`) | Network, JSON, files |
| Swift Concurrency (`async/await`, `Task`, `actor`, `@MainActor`) | Work that doesn't freeze the screen |
| Speech, AVFoundation | Listening, audio, video |
| Vision | Text in pictures |
| FoundationModels | Apple's on-device AI |
| Translation, NaturalLanguage | Languages |
| WidgetKit, ActivityKit | Home Screen widget, Dynamic Island |
| Security (Keychain), AuthenticationServices | Tokens, Google sign-in |
| WebKit, PhotosUI, ContactsUI | In-app browser, photo picker, contact picker |
| UIKit | A few places SwiftUI can't reach, through `UIViewRepresentable` |

**Outside library:** Lottie, for animations. The project also has a share extension (import from Instagram's share
button) and a widget extension.

## 11. Concurrency, a common follow-up

- **`@MainActor`:** the screen may only be changed from the main thread, so `AppEnvironment` lives there.
- **`async/await`:** wait for the server without freezing the app.
- **`actor`:** `APIClient` is one. Only one task at a time can touch its data, which prevents data races.
- **`@concurrent`:** forces heavy work into the background.

**A real bug to tell them about:** imports froze the app for seconds. A build setting made our async functions run on the
caller's thread, which was the main one. We marked them `@concurrent`, wrote a test that measures the longest freeze,
and added a rule so it can't come back. In the test, building a long recipe went from blocking for 1.15 s to about 0.1 s.

## 12. Hard questions, honest answers

**What's the weakest part of the code?**
"`AppEnvironment` is over 4,000 lines. It's easy to find things, but it does too much. New features go in their own
files, like `RecipeFinish` and `FoodTable`, and the next step is to split it."

**Is it MVVM?**
"Close to it, but not strictly. Views are the V, Codable structs are the M, and instead of one view model per screen we
have one shared observable store, plus small ones where needed, like `CookTimer` and `WebImportModel`."

**Why a class and not a struct for `AppEnvironment`?**
"Every screen must see the same object. A struct would be copied. Recipes are structs, because a copy is safer there."

**How do you test it?**
"225 unit tests for the logic: parsing, nutrition, search, sync. `scripts/verify.sh` runs them with our own rules and
fails on any compiler warning. Then we check on the Simulator. We don't have automated UI tests yet."

**How accurate is the nutrition?**
"It's an estimate, and the app says so. It uses Indian (IFCT 2017) and USDA food data. Anything it can't count is listed."

**What if the server is down?**
"The library still opens from the phone. Import tries a backup server, and a shared link can wait until one is back."

**Did you use AI to write it?**
Tell the truth about how you worked. Then show you understand it by walking through section 8 without notes.

## 13. Practise before the review

Open each of these and explain it out loud in two sentences:

1. `AICookBookApp.swift:157` and `:173`: where the state is created and shared
2. `HomeScreen.swift:52` to `:76`: `@Binding`, `@State`, `@AppStorage` and `@FocusState` side by side
3. `HealthScreens.swift:80`: `@Bindable`
4. `RootView.swift:466` and `:529`: tabs, and opening a recipe
5. `SupabaseData.swift:49`: how a backend request is built
6. `AppEnvironment.swift:3069`: the like, from tap to server
7. `supabase/cravecircle_schema.sql:212`: who can read a recipe

If you don't know an answer: "I'm not sure, but I'd look in ___." Naming the right file is a good answer.
