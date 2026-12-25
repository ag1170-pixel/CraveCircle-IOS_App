//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: Models.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Core domain data models representing recipes, ingredients, nutrition, grocery items, and user accounts.
//
// 2. ARCHITECTURAL ROLE:
//    Codable and Identifiable data contracts used across UI views, local JSON storage, and Supabase database tables.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "Models.swift defines the data contracts of CraveCircle. It includes Recipe, Ingredient, Direction, NutritionInfo, and GroceryItem. All structs conform to Codable for seamless JSON serialization and Identifiable for SwiftUI List and ForEach rendering."
//
// ==============================================================================
//

import Foundation
import SwiftUI

/// App account role. Consumers browse; approved creators and admins can publish to the feed.
enum AccountRole: String, Codable {
    case user
    case creator
    case admin

    /// Admins publish anything; approved creators publish their own recipes to the public feed.
    /// A plain user can save and import for themselves, not publish.
    var canPublish: Bool { self == .admin || self == .creator }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = AccountRole(rawValue: raw) ?? .user
    }
}

struct UserProfile: Codable, Identifiable {
    let id: String
    var username: String?
    var fullName: String?
    var avatarUrl: String?
    var role: AccountRole
    /// Short bio shown on the creator profile. Optional — a plain user can leave it blank.
    var bio: String? = nil
    /// Public social links the user chooses to show. Each is a full URL; nil / empty hides the icon.
    var instagramUrl: String? = nil
    var tiktokUrl: String? = nil
    var youtubeUrl: String? = nil
    var facebookUrl: String? = nil
    var pinterestUrl: String? = nil
    /// Admin-granted blue tick. UI shows the checkmark badge only when this is true.
    var verified: Bool = false
    /// Admin-flipped block. Bootstrap signs the user out and the server rejects writes.
    var disabled: Bool = false
    /// Set the first time this account finishes onboarding. Non-nil → skip the flow on any
    /// fresh install this id signs into. Server-authoritative so it syncs across devices.
    var onboardedAt: Date? = nil
    /// Onboarding answers that shape the home recommender. Stored on the profile so sign-in
    /// on a fresh device carries the user's cuisines + goals + sources with them.
    var preferredCuisines: [String] = []
    var goals: [String] = []
    var recipeSources: [String] = []
    var hearAbout: String? = nil

    var canPublish: Bool { role.canPublish }

    init(id: String, username: String? = nil, fullName: String? = nil, avatarUrl: String? = nil,
         role: AccountRole = .user, bio: String? = nil,
         instagramUrl: String? = nil, tiktokUrl: String? = nil,
         youtubeUrl: String? = nil, facebookUrl: String? = nil,
         pinterestUrl: String? = nil, verified: Bool = false, disabled: Bool = false,
         onboardedAt: Date? = nil,
         preferredCuisines: [String] = [], goals: [String] = [],
         recipeSources: [String] = [], hearAbout: String? = nil) {
        self.id = id
        self.username = username
        self.fullName = fullName
        self.avatarUrl = avatarUrl
        self.role = role
        self.bio = bio
        self.instagramUrl = instagramUrl
        self.tiktokUrl = tiktokUrl
        self.youtubeUrl = youtubeUrl
        self.facebookUrl = facebookUrl
        self.pinterestUrl = pinterestUrl
        self.verified = verified
        self.disabled = disabled
        self.onboardedAt = onboardedAt
        self.preferredCuisines = preferredCuisines
        self.goals = goals
        self.recipeSources = recipeSources
        self.hearAbout = hearAbout
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        fullName = try c.decodeIfPresent(String.self, forKey: .fullName)
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl)
        role = try c.decodeIfPresent(AccountRole.self, forKey: .role) ?? .user
        bio = try c.decodeIfPresent(String.self, forKey: .bio)
        instagramUrl = try c.decodeIfPresent(String.self, forKey: .instagramUrl)
        tiktokUrl = try c.decodeIfPresent(String.self, forKey: .tiktokUrl)
        youtubeUrl = try c.decodeIfPresent(String.self, forKey: .youtubeUrl)
        facebookUrl = try c.decodeIfPresent(String.self, forKey: .facebookUrl)
        pinterestUrl = try c.decodeIfPresent(String.self, forKey: .pinterestUrl)
        verified = (try c.decodeIfPresent(Bool.self, forKey: .verified)) ?? false
        disabled = (try c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? false
        onboardedAt = try c.decodeIfPresent(Date.self, forKey: .onboardedAt)
        preferredCuisines = (try c.decodeIfPresent([String].self, forKey: .preferredCuisines)) ?? []
        goals             = (try c.decodeIfPresent([String].self, forKey: .goals)) ?? []
        recipeSources     = (try c.decodeIfPresent([String].self, forKey: .recipeSources)) ?? []
        hearAbout         = try c.decodeIfPresent(String.self, forKey: .hearAbout)
    }
}

enum ImportStatus: String, Codable {
    case queued
    case downloading
    case preparing
    case transcribing
    case extracting
    case done
    case error

    var displayLabel: String {
        switch self {
        case .queued: return "Queued"
        case .downloading: return "Downloading reel"
        case .preparing: return "Getting ready to listen"
        case .transcribing: return "Transcribing audio"
        case .extracting: return "Extracting recipe"
        case .done: return "Done"
        case .error: return "Failed"
        }
    }

    var isTerminal: Bool {
        self == .done || self == .error
    }
}

struct ImportSubmitResponse: Codable {
    let jobId: String
    let poll: String?
    let status: ImportStatus?
}

struct ImportJob: Codable, Identifiable {
    let id: String
    let status: ImportStatus
    let errorMessage: String?
    let recipeId: String?
}

enum RecipeVisibility: String, Codable {
    case everyone
    case followers
    /// Shared by link (2026-12-25): anyone holding its link can open it; never in Discover,
    /// search or any feed (supabase/20261225_recipe_links.sql).
    case link
    /// Only its owner, on any of their devices (2026-12-26): how imported recipes sync
    /// (supabase/20261226_private_imports.sql).
    case `private`
}

/// A user's request to become a creator — submitted with their social handle for verification,
/// then approved/rejected by an admin.
struct CreatorRequest: Codable, Identifiable, Hashable {
    let id: String
    let userId: String
    var socialPlatform: String
    var socialHandle: String
    var socialUrl: String?
    var note: String?
    var status: String            // pending / approved / rejected
    let createdAt: Date
}

struct SharedRecipeRecord: Codable, Identifiable, Hashable {
    let id: String
    let recipeId: String
    let fromUserId: String
    let toUserId: String
    let createdAt: Date
    let channel: String?
    var recipeTitle: String?        // carried on the share so the recipient always sees the recipe
    var recipeThumbnail: String?
    var fromName: String?
    var fromUsername: String?
    var toName: String?
    var toUsername: String?

    var senderDisplay: String? { Self.displayPerson(name: fromName, username: fromUsername) }
    var recipientDisplay: String? { Self.displayPerson(name: toName, username: toUsername) }

    static func displayPerson(name: String?, username: String?) -> String? {
        let rawHandle = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let handle: String = {
            guard !rawHandle.isEmpty else { return "" }
            return rawHandle.hasPrefix("@") ? rawHandle : "@\(rawHandle)"
        }()
        let bareHandle = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !cleanName.isEmpty, !handle.isEmpty,
           cleanName.caseInsensitiveCompare(bareHandle) != .orderedSame,
           cleanName.caseInsensitiveCompare(handle) != .orderedSame {
            return "\(cleanName) (\(handle))"
        }
        if !handle.isEmpty { return handle }
        if !cleanName.isEmpty { return cleanName }
        return nil
    }
}

struct Recipe: Codable, Identifiable, Hashable {
    let id: String
    var ownerId: String
    var title: String
    var description: String?
    var prepTime: String?
    var cookTime: String?
    var servings: Int?
    var ingredients: [IngredientGroup]
    var directions: [DirectionStep]
    var thumbnailUrl: String?
    var galleryUrls: [String]? = nil   // up to 6 dish photos; the cover stays `thumbnailUrl` (= first)
    var ownerUsername: String?
    var sourceLanguage: String?   // BCP-47 code of the reel's original language, if translated
    var nutrition: RecipeNutrition?   // per-serving; server-computed from ingredients, else estimated
    /// Original source, or a local `cravecircle://import/...` provenance marker for photo imports.
    /// Import provenance is kept so imported material never enters Studio or the public catalog.
    var sourceUrl: String?
    var visibility: RecipeVisibility = .everyone
    /// Explicit meal slots the creator (or admin backfill) tagged this recipe with. Nil / empty
    /// = classifier infers from title + ingredients. Optional so old local saves decode cleanly.
    var mealTypes: [String]? = nil
    /// The ingredient lines in English, kept when the recipe was translated into the person's
    /// recipe language (Hindi, Tamil...). Nutrition and shopping read English food names, so they
    /// use this; the screen shows `ingredients`. Nil when the recipe was never translated.
    var englishIngredients: [IngredientGroup]? = nil

    /// What nutrition and shopping should read: English names when we have them.
    var ingredientsForMatching: [IngredientGroup] { englishIngredients ?? ingredients }

    /// Every ingredient line to check food names against: the English ones, plus what is on screen.
    /// Allergy and diet checks read both, so a line missing from one is still caught by the other.
    var linesForChecks: [String] {
        guard let englishIngredients else { return ingredients.flatMap(\.items) }
        return englishIngredients.flatMap(\.items) + ingredients.flatMap(\.items)
    }

    /// The food names are still in another script, so nutrition and allergy checks can't read them.
    var needsEnglishIngredients: Bool { Self.isMostlyNonLatin(ingredientsForMatching.flatMap(\.items)) }

    static func isMostlyNonLatin(_ lines: [String]) -> Bool {
        let letters = lines.joined(separator: " ").unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        return letters.filter { $0.value > 0x24F }.count * 2 > letters.count
    }

    /// The English line for one shown ingredient line, matched by position. Nil when the recipe
    /// was never translated or the line isn't one of its ingredients.
    func englishLine(for line: String) -> String? {
        guard let englishIngredients else { return nil }
        let shown = ingredients.flatMap(\.items), english = englishIngredients.flatMap(\.items)
        guard shown.count == english.count, let i = shown.firstIndex(of: line) else { return nil }
        return english[i] == line ? nil : english[i]
    }

    /// Which meal slots this recipe fits — explicit `mealTypes` if the creator picked any,
    /// otherwise the heuristic classifier. A recipe with no cues falls into lunch + dinner so
    /// it still shows in the broad middle of the day.
    var mealSlots: Set<MealSlot> {
        if let tags = mealTypes, !tags.isEmpty {
            return Set(tags.compactMap { MealSlot(rawValue: $0) })
        }
        // Worked out once per recipe version (see RecipeMemo): Home reads this for every
        // recipe on every redraw.
        return RecipeMemo.mealSlots.value(for: RecipeMemo.key(for: self)) {
            let names = linesForChecks
            let inferred = MealSlot.classify(title: title, description: description, ingredients: names)
            return inferred.isEmpty ? [.lunch, .dinner] : inferred
        }
    }

    /// True only when this recipe was imported from a social reel (Instagram / TikTok / YouTube / Facebook).
    var isImportedFromSocial: Bool { Self.isSocialImportURL(sourceUrl) }

    /// Every image for the detail gallery: the extra gallery photos if present, else just the cover.
    var galleryImages: [String] {
        let g = (galleryUrls ?? []).filter { !$0.isEmpty }
        if !g.isEmpty { return g }
        if let t = thumbnailUrl, !t.isEmpty { return [t] }
        return []
    }

    var reelUrl: URL {
        if let sourceUrl, let url = URL(string: sourceUrl) {
            return url
        }
        let cleanHandle = ownerUsername?.replacingOccurrences(of: "@", with: "") ?? "cravecircle"
        return URL(string: "https://www.instagram.com/\(cleanHandle)/") ?? URL(string: "https://www.instagram.com/reels/")!
    }

    /// Header duration is cook time only. `prepTime` stays on the model so older saves still decode,
    /// but it is never added or shown. Free-form cook values ("15 min", "1 hr 10 min") are re-formatted.
    /// No-cook dishes (an açaí bowl saved as "0 min") show no time at all instead of "0 min".
    var totalTimeText: String? {
        guard let cook = cookTime?.trimmingCharacters(in: .whitespacesAndNewlines), !cook.isEmpty else { return nil }
        if let mins = Recipe.minutes(from: cook) { return mins == 0 ? nil : Recipe.formatMinutes(mins) }
        return cook
    }

    /// "1 serving", "4 servings": never "1 servings".
    static func servingsLabel(_ count: Int) -> String {
        count == 1 ? "1 serving" : "\(count) servings"
    }

    /// Minutes parsed from a free-form duration, or nil if it holds no number. "2 hr 5 min" → 125.
    static func minutes(from text: String?) -> Int? {
        guard let t = text?.lowercased() else { return nil }
        func firstInt(unit: String) -> Int? {
            guard let re = try? NSRegularExpression(pattern: "(\\d+)\\s*" + unit),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t) else { return nil }
            return Int(t[r])
        }
        let h = firstInt(unit: "h"), m = firstInt(unit: "m")
        guard h != nil || m != nil else { return nil }
        return (h ?? 0) * 60 + (m ?? 0)
    }

    static func formatMinutes(_ m: Int) -> String {
        guard m >= 60 else { return "\(m) min" }
        let h = m / 60, rem = m % 60
        return rem == 0 ? "\(h) hr" : "\(h) hr \(rem) min"
    }

    /// The copy of this same page already in `library`. One that came out empty doesn't count.
    func samePage(in library: [Recipe]) -> Recipe? {
        guard let key = Self.importKey(sourceUrl) else { return nil }
        return library.first { Self.importKey($0.sourceUrl) == key && $0.ingredients.contains { !$0.items.isEmpty } }
    }

    /// The same reel or page whatever the share added: "instagram.com/reel/ABC/?igsh=..." and
    /// "instagram.com/reels/ABC" are one key. Nil for anything that isn't a web link.
    static func importKey(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased().hasPrefix("http") == true,
              var host = url.host?.lowercased() else { return nil }
        for prefix in ["www.", "m.", "mobile."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
        let parts = url.pathComponents.filter { $0 != "/" }
        func after(_ markers: [String]) -> String? {
            guard let i = parts.firstIndex(where: { markers.contains($0.lowercased()) }), i + 1 < parts.count else { return nil }
            return parts[i + 1]
        }
        if host.hasSuffix("instagram.com"), let code = after(["reel", "reels", "p", "tv"]) { return "ig:\(code)" }
        if host == "youtu.be", let id = parts.first { return "yt:\(id)" }
        if host.hasSuffix("youtube.com") {
            if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value {
                return "yt:\(id)"
            }
            if let id = after(["shorts", "embed", "live"]) { return "yt:\(id)" }
        }
        if host.hasSuffix("tiktok.com"), let id = after(["video"]) { return "tt:\(id)" }
        let path = parts.joined(separator: "/").lowercased()
        return path.isEmpty ? host : "\(host)/\(path)"
    }

    static func isSocialImportURL(_ raw: String?) -> Bool {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased()
        else { return false }
        let social: [String] = ["instagram.com", "tiktok.com", "youtube.com", "youtu.be", "facebook.com", "fb.watch"]
        return social.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// A food-blog page saved from the in-app browser. Stays on this phone, like a social import.
    static func isWebImportURL(_ raw: String?) -> Bool {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty
        else { return false }
        if host == "cravecircle.cc" || host.hasSuffix(".cravecircle.cc") { return false }
        return !isSocialImportURL(raw)
    }

    static func isLocalImportMarker(_ raw: String?) -> Bool {
        raw?.lowercased().hasPrefix("cravecircle://import/") == true
    }

    /// Where an on-device video import says it came from. A reel link or a picked video stays on
    /// this phone (it may be someone else's content). A clip the creator uploads in Studio is
    /// their own, so it is marked as a Studio upload and can be published.
    static func videoImportSource(reelLink: String?, studioUpload: Bool, id: String) -> String {
        if let reelLink { return reelLink }
        return studioUpload ? "cravecircle://studio/video/\(id)" : "cravecircle://import/reel/\(id)"
    }

    var staysOnThisPhone: Bool {
        Self.isSocialImportURL(sourceUrl)
            || Self.isWebImportURL(sourceUrl)
            || Self.isLocalImportMarker(sourceUrl)
    }

    /// Written in the app by this account. A web page or someone else's reel is not created.
    func wasWrittenHere(by username: String?) -> Bool {
        if staysOnThisPhone || id.hasPrefix("web-") { return false }
        let handle = ownerUsername?.replacingOccurrences(of: "@", with: "").lowercased() ?? ""
        if handle.isEmpty || handle == "you" { return true }
        let mine = username?.replacingOccurrences(of: "@", with: "").lowercased() ?? ""
        return !mine.isEmpty && handle == mine
    }
}

struct IngredientGroup: Codable, Hashable {
    var groupName: String?
    var items: [String]

    init(groupName: String?, items: [String]) {
        let cleaned = IngredientListFormat.normalize(groupName: groupName, items: items)
        self.groupName = cleaned.groupName
        self.items = cleaned.items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decodeIfPresent(String.self, forKey: .groupName)
        let items = try c.decodeIfPresent([String].self, forKey: .items) ?? []
        self.init(groupName: name, items: items)
    }

    /// Blank row placeholder for the recipe editor forms only; saved/decoded groups strip empty items.
    static func emptyDraft(groupName: String? = nil) -> IngredientGroup {
        var group = IngredientGroup(groupName: groupName, items: [])
        group.items = [""]
        return group
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(groupName, forKey: .groupName)
        try c.encode(items, forKey: .items)
    }

    private enum CodingKeys: String, CodingKey { case groupName, items }
}

/// Drops the parenthetical caption-tag block creators paste under a recipe.
/// A real note such as "(optional)" or "(finely chopped)" stays on its ingredient.
enum IngredientListFormat {
    private static let socialTokens = ["recipe", "reel", "viral", "blogger", "foodporn", "shorts", "foodie"]

    /// Every recipe read from disk or the server comes through here, and the same feed is read many
    /// times. The answer only depends on the lines, so each list is cleaned once.
    static func normalize(groupName: String?, items: [String]) -> (groupName: String?, items: [String]) {
        let key = [groupName ?? "\u{0}"] + items
        if let hit = cleaned.value(for: key) { return hit }
        let made = normalizeNow(groupName: groupName, items: items)
        cleaned.keep(made, for: key)
        return made
    }

    private static let cleaned = CleanedLists()

    private final class CleanedLists: @unchecked Sendable {
        private let lock = NSLock()
        private var lists: [[String]: (groupName: String?, items: [String])] = [:]
        func value(for key: [String]) -> (groupName: String?, items: [String])? { lock.withLock { lists[key] } }
        func keep(_ value: (groupName: String?, items: [String]), for key: [String]) {
            lock.withLock {
                if lists.count >= 5_000 { lists.removeAll(keepingCapacity: true) }
                lists[key] = value
            }
        }
    }

    private static func normalizeNow(groupName: String?, items: [String]) -> (groupName: String?, items: [String]) {
        let name = groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let keptName = (name?.isEmpty == true || (name != nil && isTagDump(name!))) ? nil : name
        let rows = items.compactMap { cleanedItem($0) }
        return (keptName, mergingRepeats(rows))
    }

    /// One row per ingredient in a list. Food sites flatten their sections into one list, so a
    /// vada pav page gives "4 garlic cloves" (filling) and "6 garlic cloves" (chutney); the page
    /// then shows "lahsun ki kali" twice. Rows that name the same food (as shown, Indian names
    /// included, prep words ignored) become one row with the amounts added: "10 garlic cloves".
    /// Amounts in different units are kept side by side ("1 cup + 2 tbsp"). Separate groups
    /// ("For the chutney") are not merged: there the repeat is labelled and meant.
    static func mergingRepeats(_ items: [String]) -> [String] {
        var slots: [[String]] = []
        var slotFor: [String: Int] = [:]
        for line in items {
            let key = foodKey(line)
            if !key.isEmpty, let at = slotFor[key] {
                slots[at].append(line)
            } else {
                if !key.isEmpty { slotFor[key] = slots.count }
                slots.append([line])
            }
        }
        return slots.map { $0.count == 1 ? $0[0] : mergedLine($0) }
    }

    /// How a food is cut or sized. It is still the same food. "Dried", "raw", "whole", "ground"
    /// are left in: raw banana and banana, or whole and ground jeera, are different things.
    private static let cutWords: Set<String> = [
        "minced", "chopped", "sliced", "diced", "crushed", "grated", "finely", "roughly", "thinly",
        "fresh", "freshly", "peeled", "cubed", "halved", "quartered", "julienned", "shredded",
        "large", "small", "medium", "softened", "melted",
    ]

    /// The food a row names, the way the page can show it: "garlic cloves" and "cloves garlic"
    /// are both "lahsun ki kali", "minced garlic" and "garlic" are both "lahsun". Empty for a
    /// row with no name to match on.
    private static func foodKey(_ line: String) -> String {
        let name = displayParts(IndianIngredientNames.apply(line)).name
        var words = GrocerySort.coreName(name).split(separator: " ").map(String.init)
            .filter { !cutWords.contains($0) }
        if var last = words.popLast() {
            if last.hasSuffix("oes") { last.removeLast(2) }
            else if last.hasSuffix("s"), !last.hasSuffix("ss"), last.count > 3 { last.removeLast() }
            words.append(last)
        }
        return words.joined(separator: " ")
    }

    private static func mergedLine(_ lines: [String]) -> String {
        let parts = lines.map(displayParts)
        guard parts.contains(where: { !$0.amount.isEmpty }) else { return lines[0] }
        var first = parts.first { !$0.amount.isEmpty } ?? parts[0]
        let amount: String
        if let added = addedAmounts(parts.map(\.amount)) {
            amount = added
        } else {
            // "4 garlic cloves" + "6 cloves garlic": in English the unit sits in different places
            // ("4" vs "6 cloves"). Read as shown they are "4 / 6 lahsun ki kali", which add up.
            // Keep the English name of a row whose amount reads the same both ways.
            let shown = lines.map { displayParts(IndianIngredientNames.apply($0)) }
            if let added = addedAmounts(shown.map(\.amount)),
               let row = parts.indices.first(where: { !parts[$0].amount.isEmpty && parts[$0].amount == shown[$0].amount }) {
                amount = added
                first = parts[row]
            } else {
                amount = GrocerySort.combinedAmount(parts.map(\.amount))   // "1 cup + 2 tbsp"
            }
        }
        return first.nameDashAmount ? "\(first.name) — \(amount)" : "\(amount) \(first.name)"
    }

    /// Size words in an amount ("2 small") do not stop two amounts from adding up.
    private static let sizeWords: Set<String> = ["small", "medium", "large", "big"]
    private static let countableUnits: Set<String> = [
        "cup", "teaspoon", "tablespoon", "clove", "piece", "slice", "gram", "pinch", "inch",
    ]

    /// Amounts in one unit added up, ranges included: "¼ teaspoon" + "¼ to ½ teaspoon" =
    /// "½ to ¾ teaspoon", "2 small" + "6 to 8" = "8 to 10". nil when the units differ or an
    /// amount can't be read.
    static func addedAmounts(_ amounts: [String]) -> String? {
        let given = amounts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard given.count > 1 else { return given.first }
        let read = given.map(readAmount)
        guard read.allSatisfy({ $0 != nil }) else { return nil }
        let all = read.compactMap { $0 }
        guard all.allSatisfy({ $0.unitKey == all[0].unitKey }) else { return nil }
        let lo = all.reduce(0) { $0 + $1.lo }
        let hi = all.reduce(0) { $0 + $1.hi }
        var text = hi > lo + 0.001 ? "\(fraction(lo)) to \(fraction(hi))" : fraction(lo)
        let key = all[0].unitKey
        if !key.isEmpty {
            let unit = countableUnits.contains(key) ? (hi > 1 ? key + (key == "pinch" || key == "inch" ? "es" : "s") : key)
                                                    : all[0].unitText
            text += " \(unit)"
        }
        return text
    }

    private static func readAmount(_ s: String) -> (lo: Double, hi: Double, unitKey: String, unitText: String)? {
        let num = #"(\d*\s?[¼½¾⅓⅔⅛]|\d+(?:\.\d+)?(?:/\d+)?)"#
        let pattern = "^\(num)(?:\\s*(?:to|-|–)\\s*\(num))?\\s*(.*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let loRange = Range(m.range(at: 1), in: s), let lo = number(String(s[loRange])) else { return nil }
        let hi = Range(m.range(at: 2), in: s).flatMap { number(String(s[$0])) } ?? lo
        let rest = Range(m.range(at: 3), in: s).map { String(s[$0]) } ?? ""
        let words = rest.lowercased().split(separator: " ").map(String.init).filter { !sizeWords.contains($0) }
        let unitText = rest.split(separator: " ").map(String.init).filter { !sizeWords.contains($0.lowercased()) }
            .joined(separator: " ")
        var key = words.joined(separator: " ")
        switch key {
        case "tsp", "tsps", "teaspoons": key = "teaspoon"
        case "tbsp", "tbsps", "tablespoons", "tbs": key = "tablespoon"
        case "g", "grams": key = "gram"
        case "pinches": key = "pinch"
        case "inches": key = "inch"
        default: if key.hasSuffix("s"), !key.hasSuffix("ss"), key.count > 3 { key.removeLast() }
        }
        return (lo, hi, key, unitText)
    }

    private static func number(_ t: String) -> Double? {
        let glyphs: [Character: Double] = ["¼": 0.25, "½": 0.5, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125]
        let s = t.replacingOccurrences(of: " ", with: "")
        if let last = s.last, let g = glyphs[last] {
            let whole = s.dropLast()
            return (whole.isEmpty ? 0 : Double(whole) ?? 0) + g
        }
        if s.contains("/") {
            let f = s.split(separator: "/")
            guard f.count == 2, let n = Double(f[0]), let d = Double(f[1]), d != 0 else { return nil }
            return n / d
        }
        return Double(s)
    }

    /// 1.5 → "1½", 0.75 → "¾", 2 → "2". Recipes write halves and quarters, not decimals.
    private static func fraction(_ v: Double) -> String {
        let whole = Int(v.rounded(.down))
        let rest = v - Double(whole)
        let glyphs: [(Double, String)] = [(0.125, "⅛"), (0.25, "¼"), (1.0 / 3, "⅓"), (0.5, "½"), (2.0 / 3, "⅔"), (0.75, "¾")]
        if rest < 0.02 { return "\(whole)" }
        if rest > 0.98 { return "\(whole + 1)" }
        if let g = glyphs.first(where: { abs($0.0 - rest) < 0.02 }) { return whole == 0 ? g.1 : "\(whole)\(g.1)" }
        let rounded = (v * 100).rounded() / 100
        return String(rounded)
    }

    /// Amount and name for one ingredient row. "Chickpeas / kabuli chana — 1¼ cups dried (250g)"
    /// reads amount-then-name. A line that already starts with the amount ("600g chicken") stays that way.
    /// "(250g)" stays on the amount. "(optional)" and "(finely chopped)" stay on the name.
    struct DisplayParts: Equatable {
        var amount: String
        var name: String
        /// Stored as "name — amount". The amount is the whole right-hand side, including "(250g)".
        var nameDashAmount: Bool = false
    }

    /// Drop blog asides so a line can be cooked from. A weight such as "(30 grams)" stays. "((adjust to taste))" goes.
    static func cookLine(_ raw: String) -> String {
        var s = raw
        var guardrail = 0
        while guardrail < 12, s.contains("("), let regex = bracket {
            guardrail += 1
            let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
            if matches.isEmpty { break }
            var changed = false
            for match in matches.reversed() {
                guard let span = Range(match.range, in: s), let body = Range(match.range(at: 1), in: s) else { continue }
                let kept = measurement(String(s[body])).map { "(\($0))" } ?? ""
                let original = String(s[span])
                guard kept != original else { continue }
                s.replaceSubrange(span, with: kept)
                changed = true
            }
            if !changed { break }
        }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let bracket = try? NSRegularExpression(pattern: #"\(([^()]*)\)"#)
    private static let weight = try? NSRegularExpression(
        pattern: #"^(\d+(?:\.\d+)?(?:\s*(?:to|-|–)\s*\d+(?:\.\d+)?)?)\s*(grams?|g|ml|oz|kg)$"#)

    private static func measurement(_ inner: String) -> String? {
        let t = inner.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let regex = weight,
              let match = regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
              match.numberOfRanges > 2,
              let number = Range(match.range(at: 1), in: t),
              let unit = Range(match.range(at: 2), in: t) else { return nil }
        let name = t[unit].hasPrefix("gram") ? "g" : String(t[unit])
        return "\(t[number]) \(name)"
    }

    /// True when no ingredient line has an amount (a reel that never said how much). Servings
    /// then change how many packs the cart buys, not any amount on the page.
    static func givesNoAmounts(_ lines: [String]) -> Bool {
        !lines.isEmpty && lines.allSatisfy { displayParts($0).amount.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func displayParts(_ raw: String) -> DisplayParts {
        let line = cookLine(raw)
        if let flipped = nameThenAmount(line) {
            return DisplayParts(amount: flipped.amount, name: flipped.name, nameDashAmount: true)
        }
        let leading = GrocerySort.splitQuantity(line)
        if !leading.qty.isEmpty { return DisplayParts(amount: leading.qty, name: leading.name) }
        return DisplayParts(amount: "", name: line)
    }

    /// Scale a "name — amount" line by its amount. Other lines stay on the leading-quantity scaler.
    static func scaledLine(_ raw: String, from base: Int, to target: Int) -> String {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard base != target, let flipped = nameThenAmount(line) else {
            return IngredientScaler.scale(text: raw, from: base, to: target)
        }
        let amount = IngredientScaler.scale(text: flipped.amount, from: base, to: target)
        return "\(flipped.name) — \(amount)"
    }

    /// True when the row says how much ("2 cups rice", "Garlic — 4 cloves"). "Salt" and
    /// "coriander to garnish" do not, so changing servings can't change them.
    static func hasAmount(_ line: String) -> Bool {
        !displayParts(line).amount.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// How many rows give no amount. All of them: servings can't change the list at all.
    static func rowsWithoutAmount(_ lines: [String]) -> Int {
        lines.filter { !hasAmount($0) }.count
    }

    /// ponytail: the rightmost spaced dash whose right side starts with a quantity.
    /// A glued pair ("methi - 1 tsp and hing — 1 pinch") keeps the left item inside the name.
    /// Upgrade path: split once per dash that introduces its own quantity.
    private static func nameThenAmount(_ line: String) -> DisplayParts? {
        let separators = [" — ", " – ", " - "]
        var best: (name: String, amount: String, at: String.Index)?
        for sep in separators {
            var search = line.startIndex
            while let range = line.range(of: sep, range: search..<line.endIndex) {
                let left = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !left.isEmpty, !right.isEmpty,
                   !startsWithQuantity(left), startsWithQuantity(right),
                   best == nil || range.lowerBound >= best!.at {
                    best = (String(left), String(right), range.lowerBound)
                }
                search = range.upperBound
            }
        }
        guard let best else { return nil }
        return DisplayParts(amount: best.amount, name: best.name, nameDashAmount: true)
    }

    private static func startsWithQuantity(_ s: String) -> Bool {
        guard let first = s.first else { return false }
        if first.isNumber { return true }
        let word = s.prefix { $0.isLetter }.lowercased()
        return ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "half", "quarter"].contains(word)
    }

    /// nil when the whole row is a tag dump. Otherwise the ingredient, with a trailing tag block removed.
    /// Food sites nest brackets ("2 cups flour ((240 grams) (atta))", "1 chilli (chopped (optional))")
    /// and drop the space after a comma ("flour,oil"). One plain bracket per note, empty brackets
    /// gone, a space after each comma between words ("1,000" keeps its comma).
    static func tidyText(_ text: String) -> String {
        var out = text.replacingOccurrences(of: #",(?=\p{L})"#, with: ", ", options: .regularExpression)
        guard out.contains("(") else { return out }
        var previous = ""
        while previous != out {
            previous = out
            out = out.replacingOccurrences(of: #"\(\s*\)"#, with: "", options: .regularExpression)
            // "((240 grams) (atta))" -> "(240 grams) (atta)": a bracket holding only brackets.
            out = out.replacingOccurrences(of: #"\(\s*((?:\([^()]*\)\s*)+)\)"#, with: "$1", options: .regularExpression)
            // "(chopped (optional))" -> "(chopped, optional)"
            out = out.replacingOccurrences(of: #"\(([^()]*?)[\s,]*\(([^()]*)\)\s*\)"#, with: "($1, $2)", options: .regularExpression)
            out = out.replacingOccurrences(of: #"\s+\)"#, with: ")", options: .regularExpression)
            out = out.replacingOccurrences(of: #"\(\s+"#, with: "(", options: .regularExpression)
            out = out.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    static func trimmingInvisible(_ raw: String) -> String {
        let withoutInvisible = String(raw.unicodeScalars.filter {
            $0 != "\u{200B}" && $0 != "\u{200C}" && $0 != "\u{200D}"
                && $0 != "\u{2060}" && $0 != "\u{FEFF}" && $0 != "\u{00AD}"
        })
        return withoutInvisible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when an ingredient string still has visible food or amount text after normalization
    /// and `cookLine` stripping (rejects "", whitespace, zero-width chars, bullets, and parenthetical-only lines).
    static func isDisplayableIngredient(_ raw: String) -> Bool {
        let clean = trimmingInvisible(raw)
        guard !clean.isEmpty, !isTagDump(clean) else { return false }
        let stripped = strippingTrailingTagDump(clean).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty, !isTagDump(stripped) else { return false }
        let parts = displayParts(stripped)
        let visible = trimmingInvisible(parts.name) + trimmingInvisible(parts.amount)
        return visible.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    static func cleanedItem(_ raw: String) -> String? {
        let invisibleTrimmed = trimmingInvisible(raw)
        guard !invisibleTrimmed.isEmpty else { return nil }
        let withoutBullet = invisibleTrimmed.replacingOccurrences(
            of: #"^(?:[•*·]|[-–—]+)\s+"#,
            with: "",
            options: .regularExpression
        )
        let trimmed = tidyText(withoutBullet.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.isEmpty { return nil }
        if isTagDump(trimmed) { return nil }
        let stripped = strippingTrailingTagDump(trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.isEmpty || isTagDump(stripped) { return nil }
        let cooked = trimmingInvisible(cookLine(stripped))
        guard cooked.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else {
            return nil
        }
        return stripped
    }

    /// A caption tag dump: a comma-list of social tokens, a long one-word tag run, or a #hashtag line.
    /// Short kitchen notes are not dumps.
    static func isTagDump(_ raw: String) -> Bool {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.filter({ $0 == "#" }).count >= 2 { return true }
        let wrapped = line.hasPrefix("(") && line.hasSuffix(")")
        let body = wrapped
            ? String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            : line
        let parts = body.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // A real ingredient has a space ("1 onion, chopped", "Chopped coriander (...)").
        // Tag dumps are a comma-list of single smashed words.
        let single = parts.filter { !$0.contains(" ") && $0.rangeOfCharacter(from: .decimalDigits) == nil }
        guard !parts.isEmpty, single.count == parts.count else { return false }
        let hits = parts.filter { part in
            let lower = part.lowercased()
            return socialTokens.contains { lower.contains($0) }
        }.count
        if hits >= 2 && parts.count >= 4 { return true }
        return parts.count >= 8 && (wrapped || hits >= 1)
    }

    private static func strippingTrailingTagDump(_ line: String) -> String {
        guard line.hasSuffix(")"), let open = line.lastIndex(of: "(") else { return line }
        let inner = line[line.index(after: open)..<line.index(before: line.endIndex)]
        guard isTagDump("(\(inner))") else { return line }
        return String(line[..<open]).trimmingCharacters(in: CharacterSet(charactersIn: " -–—,;"))
    }
}

/// One short line under the title. Seeded recipes already have one. An import often only has
/// "Extracted from @…" or nothing, so the page says what the dish is made with.
enum DishBlurb {
    /// `translated`: the recipe was put into another language (it has `englishIngredients`). Then
    /// there is no English "Made with ..." line: it would mix English words with translated names.
    static func line(title: String, stored: String?, items: [String], translated: Bool = false) -> String? {
        let kept = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !kept.isEmpty, !isPlaceholder(kept) { return kept }
        if translated { return nil }
        let names = items.compactMap { readableName($0, title: title) }.reduce(into: [String]()) { acc, name in
            if acc.count < 3, !acc.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                acc.append(name)
            }
        }
        guard !names.isEmpty else { return nil }
        switch names.count {
        case 1: return "Made with \(names[0])."
        case 2: return "Made with \(names[0]) and \(names[1])."
        default: return "Made with \(names[0]), \(names[1]), and \(names[2])."
        }
    }

    static func isPlaceholder(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("extracted from @") || lower.hasPrefix("freshly extracted")
    }

    private static func readableName(_ raw: String, title: String) -> String? {
        let parts = IngredientListFormat.displayParts(raw)
        var name = parts.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let paren = name.firstIndex(of: "(") {
            name = String(name[..<paren])
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " -–—,;"))
        guard name.count >= 2, name.caseInsensitiveCompare(title) != .orderedSame else { return nil }
        return name
    }
}

struct GroceryItem: Codable, Identifiable, Equatable {
    let id: String
    let ingredientName: String
    var checked: Bool
    var recipeName: String? = nil   // the dish this came from; nil = added by hand. Groups the list by dish.
    var servings: Int? = nil        // how many people the dish was added for; nil = unknown / by hand
    /// The same line in English when `ingredientName` is in another language (a Hindi or Tamil
    /// recipe). A shop search uses this. Nil when the line is already English.
    var englishName: String? = nil

    /// What a shop search should use: always English.
    var shoppingName: String { englishName ?? ingredientName }
}

struct DirectionStep: Codable, Hashable {
    var stepIndex: Int
    var text: String
    /// The part of the recipe this step belongs to, as the source names it ("Preparation",
    /// "Frying"). Nil for recipes without parts; older saved recipes decode as nil.
    var section: String? = nil
}


// MARK: - Social & Circle Models

struct FriendItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var username: String
    var bio: String?
    var recipesCount: Int = 0
    var avatarAsset: String? = nil
    var initials: String {
        let parts = name.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        let clean = username.replacingOccurrences(of: "@", with: "")
        return String(clean.prefix(2)).uppercased()
    }

    static let samples: [FriendItem] = [
        .init(id: UUID(), name: "Nada Al-Hassan", username: "@nada_dl", bio: "Gourmet burger enthusiast & recipe creator", recipesCount: 8, avatarAsset: "recipe_hot_honey_chicken"),
        .init(id: UUID(), name: "Aditya Gupta", username: "@Aditya.Gupta", bio: "Meal prep master & macro-friendly cooking", recipesCount: 12, avatarAsset: "recipe_chipotle_bowl"),
        .init(id: UUID(), name: "Kristy Graver", username: "@Kristy.Graver", bio: "Coastal comfort & rustic seafood kitchen", recipesCount: 6, avatarAsset: "recipe_tuscan_salmon"),
        .init(id: UUID(), name: "Dev Sharma", username: "@deveats", bio: "Air fryer experiments & street food spins", recipesCount: 15, avatarAsset: "recipe_korean_wings"),
        .init(id: UUID(), name: "Priya Menon", username: "@priyacooks", bio: "Plant-forward fresh & vibrant greens", recipesCount: 9, avatarAsset: "recipe_green_pasta")
    ]
}

struct FriendRequestItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var username: String
    var initials: String {
        let parts = name.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        let clean = username.replacingOccurrences(of: "@", with: "")
        return String(clean.prefix(2)).uppercased()
    }

    static let incoming: [FriendRequestItem] = [
        .init(id: UUID(), name: "Priya Menon", username: "@priyacooks"),
        .init(id: UUID(), name: "Dev Sharma", username: "@deveats"),
        .init(id: UUID(), name: "Zaatar & Zeal", username: "@zaatarandzeal")
    ]
    static let outgoing: [FriendRequestItem] = [
        .init(id: UUID(), name: "Aisha Khan", username: "@aishaskitchen"),
        .init(id: UUID(), name: "Sanjeev Kapoor", username: "@Sanjeev.Kapoor")
    ]
    static let incomingSamples: [FriendRequestItem] = incoming
    static let outgoingSamples: [FriendRequestItem] = outgoing
}

struct CollectionItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var count: Int
    var shared: Bool
    var imageName: String
    var recipeIds: [String] = []

    static let owned: [CollectionItem] = [
        .init(name: "High Protein Meal Prep", count: 5, shared: false, imageName: "recipe_chipotle_bowl", recipeIds: ["recipe-chipotle-burrito-bowl", "recipe-hot-honey-chicken", "recipe-spicy-paneer-wrap"]),
        .init(name: "Weeknight Dinners", count: 8, shared: false, imageName: "recipe_tuscan_salmon", recipeIds: ["recipe-tuscan-salmon", "recipe-tomato-rigatoni", "recipe-butter-chicken"]),
        .init(name: "15-Minute Quick Fixes", count: 6, shared: false, imageName: "recipe_tomato_rigatoni", recipeIds: ["recipe-tomato-rigatoni", "recipe-green-goddess-pasta", "recipe-spicy-paneer-wrap"]),
        .init(name: "Weekend Brunch & Bakes", count: 4, shared: false, imageName: "recipe_souffle_pancakes", recipeIds: ["recipe-souffle-pancakes", "recipe-shakshuka"]),
        .init(name: "Air Fryer Staples", count: 5, shared: false, imageName: "recipe_korean_wings", recipeIds: ["recipe-korean-wings", "recipe-hot-honey-chicken"])
    ]
    static let shared: [CollectionItem] = [
        .init(name: "Circle Favorites", count: 14, shared: true, imageName: "recipe_hot_honey_chicken", recipeIds: ["recipe-hot-honey-chicken", "recipe-butter-chicken", "recipe-tuscan-salmon"]),
        .init(name: "Roommate Dinners", count: 6, shared: true, imageName: "recipe_paneer_wrap", recipeIds: ["recipe-spicy-paneer-wrap", "recipe-tomato-rigatoni"]),
        .init(name: "Cheat Day Cravings", count: 9, shared: true, imageName: "recipe_butter_chicken", recipeIds: ["recipe-butter-chicken", "recipe-korean-wings", "recipe-hot-honey-chicken"])
    ]
    static let ownedSamples: [CollectionItem] = owned
    static let sharedSamples: [CollectionItem] = shared

    /// Recipes that were added to this collection. An empty collection is empty.
    func matching(in recipes: [Recipe]) -> [Recipe] {
        guard !recipeIds.isEmpty else { return [] }
        return recipes.filter { recipeIds.contains($0.id) }
    }
}

/// Blocks harassment in comments. Whole words only, so "mustard" and "mouth" still pass.
enum CommentModeration {
    private static let words: Set<String> = [
        "fuck", "fucking", "fucker", "fucked", "shit", "bitch", "bastard", "asshole",
        "dick", "cock", "pussy", "cunt", "slut", "whore", "nigger", "nigga", "faggot",
        "retard", "rape", "rapist",
        "madarchod", "behenchod", "bhosdike", "bhosdi", "chutiya", "chutiye", "gandu",
        "randi", "harami", "muth", "muthmar", "mardu", "lund", "lauda", "jhatu", "gaand"
    ]
    private static let phrases = ["kill yourself", "kys", "muth mar"]

    static func isBlocked(_ text: String) -> Bool {
        let folded = text.lowercased()
            .replacingOccurrences(of: "@", with: "a")
            .replacingOccurrences(of: "$", with: "s")
            .replacingOccurrences(of: "0", with: "o")
            .replacingOccurrences(of: "1", with: "i")
        let tokens = folded.split { !$0.isLetter }.map { String($0) }
        if tokens.contains(where: { words.contains($0) }) { return true }
        let sentence = tokens.joined(separator: " ")
        return phrases.contains { sentence.contains($0) }
    }
}

struct SearchDemandAlert: Codable, Identifiable, Hashable {
    var id: UUID
    var kind: String
    var queryKey: String
    var title: String
    var message: String
    var askCount: Int
    var createdAt: Date
}

struct CircleNotificationItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var message: String
    var timeAgo: String
    var symbol: String
    var isRead: Bool = false
    var recipeId: String? = nil
    /// Real event time so the screen can group rows into Today / Yesterday / Last 7 days.
    /// Optional so saves written before this field exists still decode cleanly.
    var createdAt: Date? = nil
    /// Comma-separated recipe ids merged into this notification row. Used by the 30-minute
    /// like-bundling logic in AppEnvironment — a single "You liked X and 2 others" row stays
    /// one row even as more likes fire. Optional for back-compat with older saves.
    var bundledRecipeIdsCSV: String? = nil
    /// What made this row ("like-bundle", "share-received"). Rows are matched on this, never on their title text.
    /// Optional so older saves still decode.
    var kind: String? = nil
    /// Cloud `cravecircle.shares.id` for a received-share notification so repeated/concurrent syncs
    /// never create duplicates and historical timestamps are preserved. Optional for back-compat.
    var shareId: String? = nil

    /// Convenience: the recipes rolled up into this bundle. Empty for everything except batched likes.
    var bundledRecipeIds: Set<String> {
        guard let csv = bundledRecipeIdsCSV, !csv.isEmpty else {
            if let r = recipeId, !r.isEmpty { return [r] }
            return []
        }
        return Set(csv.split(separator: ",").map(String.init))
    }

    static let samples: [CircleNotificationItem] = [
        .init(title: "New Recipe in Circle", message: "@nada_dl shared 'Hot Honey Crispy Chicken Burger'", timeAgo: "10m ago", symbol: "fork.knife.circle.fill", isRead: false, recipeId: "recipe-hot-honey-chicken"),
        .init(title: "Friend Request Accepted", message: "@priyacooks accepted your Circle request", timeAgo: "1h ago", symbol: "person.crop.circle.badge.checkmark", isRead: false),
        .init(title: "Recipe Saved", message: "@Aditya.Gupta saved your 'Spicy Paneer Tikka Wrap'", timeAgo: "3h ago", symbol: "bookmark.fill", isRead: true, recipeId: "recipe-spicy-paneer-wrap"),
        .init(title: "New Shared Collection", message: "@deveats invited you to 'Roommate Dinners'", timeAgo: "1d ago", symbol: "folder.badge.plus", isRead: true)
    ]

    /// Demo rows that used to ship as a new account's activity. A real alert never uses these messages.
    static func withoutSamples(_ items: [CircleNotificationItem]) -> [CircleNotificationItem] {
        let demo = Set(samples.map(\.message))
        return items.filter { !demo.contains($0.message) }
    }
}

// MARK: - Recipe Comments Model

struct RecipeComment: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var recipeId: String
    var authorName: String
    var authorUsername: String
    var text: String
    var timeAgo: String
    var likesCount: Int = 0
    var isLiked: Bool = false
    var imageData: Data? = nil      // optional photo: "here's how mine turned out"
    /// The same photo once it is on the server, so everyone sees it (not just the poster's phone).
    var imageURL: String? = nil
    var createdAt: Date? = nil
    /// What the row shows. A synced comment uses the real time; older local rows keep their label.
    var displayTime: String {
        guard let createdAt else { return timeAgo }
        let age = Date().timeIntervalSince(createdAt)
        if age < 45 { return "Just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: createdAt, relativeTo: Date())
    }
    var initials: String {
        let parts = authorName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        let clean = authorUsername.replacingOccurrences(of: "@", with: "")
        return String(clean.prefix(2)).uppercased()
    }

    var sampleKey: String { "\(authorUsername)|\(text)" }

    /// Server list wins. A comment still waiting to upload stays. The demo rows do not.
    /// Photos and like counts come from the server; the poster's own copy of the photo is kept
    /// so it shows instantly while the shared one loads.
    /// Merge the shared thread with this phone's copy. Any row missing from `remote` is dropped
    /// (so deletions by the author, recipe owner, or admin propagate to every phone, including
    /// guests) unless its id is explicitly in `pendingIds` (still waiting to appear on the server).
    static func synced(remote: [RecipeComment], local: [RecipeComment], pendingIds: Set<UUID> = []) -> [RecipeComment] {
        let demo = Set(defaultSamples.values.flatMap { $0.map(\.sampleKey) })
        let remoteIds = Set(remote.map(\.id))
        let localById = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pending = local.filter { pendingIds.contains($0.id) && !remoteIds.contains($0.id) && !demo.contains($0.sampleKey) }
        let filled = remote.map { row -> RecipeComment in
            var copy = row
            if let old = localById[row.id] {
                copy.imageData = old.imageData
                if copy.imageURL == nil { copy.imageURL = old.imageURL }
            }
            return copy
        }
        return (pending + filled).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    }

    static let defaultSamples: [String: [RecipeComment]] = [
        "recipe-hot-honey-chicken": [
            .init(recipeId: "recipe-hot-honey-chicken", authorName: "Dev Sharma", authorUsername: "@deveats", text: "Made this for dinner yesterday, the crunch was unbelievable! Used Frank's RedHot for the honey glaze 🔥", timeAgo: "2h ago", likesCount: 5, isLiked: true),
            .init(recipeId: "recipe-hot-honey-chicken", authorName: "Priya Menon", authorUsername: "@priyacooks", text: "Such a great weeknight dinner! The slaw cuts through the richness perfectly.", timeAgo: "5h ago", likesCount: 2, isLiked: false)
        ],
        "recipe-spicy-paneer-wrap": [
            .init(recipeId: "recipe-spicy-paneer-wrap", authorName: "Aditya Gupta", authorUsername: "@Aditya.Gupta", text: "The marinade ratio is perfection. I added pickled red onions on top!", timeAgo: "1d ago", likesCount: 8, isLiked: true),
            .init(recipeId: "recipe-spicy-paneer-wrap", authorName: "Zaatar & Zeal", authorUsername: "@zaatarandzeal", text: "Air fried the paneer cubes at 200°C for 6 mins and they came out so soft and smoky.", timeAgo: "2d ago", likesCount: 4, isLiked: false)
        ],
        "recipe-tuscan-salmon": [
            .init(recipeId: "recipe-tuscan-salmon", authorName: "Nada Al-Hassan", authorUsername: "@nada_dl", text: "Restaurant quality at home! The sun-dried tomato cream sauce is liquid gold.", timeAgo: "3h ago", likesCount: 6, isLiked: true)
        ],
        "recipe-tomato-rigatoni": [
            .init(recipeId: "recipe-tomato-rigatoni", authorName: "Kristy Graver", authorUsername: "@Kristy.Graver", text: "Tearing the fresh burrata over hot pasta is pure therapy. 10/10 comfort meal!", timeAgo: "4h ago", likesCount: 11, isLiked: true)
        ]
    ]
}

// MARK: - Meal Plan

enum MealSlot: String, Codable, CaseIterable, Hashable, Identifiable {
    case breakfast, lunch, dinner, snack
    var id: String { rawValue }

    /// Calendar color for this meal: breakfast yellow, lunch blue, dinner coral, snack green.
    var color: Color {
        switch self {
        case .breakfast: return Color(hex: "E8C35A")
        case .lunch:     return Color(hex: "8AA7BF")
        case .dinner:    return Color(hex: "D9634A")
        case .snack:     return Color(hex: "8DB58A")
        }
    }

    /// Default slot picked from a cook time — "when it is" nudges the user to the right slot
    /// without them having to tap anything. User can override, of course.
    static func suggested(for date: Date, in calendar: Calendar = .current) -> MealSlot {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 0..<10:   return .breakfast
        case 10..<15:  return .lunch
        case 17..<22:  return .dinner
        default:       return .snack
        }
    }

    /// Keyword set used by the heuristic classifier below. Covers the long tail without a model;
    /// cheap to run on every recipe render. If a recipe ever stores an explicit `mealTypes`
    /// array we fall back to this only when the array is empty.
    private static let keywords: [MealSlot: Set<String>] = [
        .breakfast: ["breakfast", "pancake", "waffle", "omelette", "omelet", "scramble",
                     "oatmeal", "porridge", "granola", "muesli", "cereal", "smoothie",
                     "yogurt", "toast", "bagel", "french toast", "crepe", "paratha",
                     "idli", "dosa", "upma", "poha", "chilaquiles", "frittata", "quiche",
                     "overnight oats", "eggs benedict", "shakshuka", "muffin"],
        .lunch:     ["lunch", "sandwich", "wrap", "salad", "soup", "bowl", "burrito",
                     "taco", "panini", "pita", "flatbread", "quesadilla", "poke",
                     "grain bowl", "noodle soup", "ramen", "pho", "bun bowl"],
        .dinner:    ["dinner", "curry", "biryani", "lasagna", "roast", "steak", "stew",
                     "casserole", "risotto", "paella", "tagine", "shepherd", "bolognese",
                     "pasta", "pizza", "stir fry", "stir-fry", "fried rice",
                     "pot roast", "braise", "ribs", "schnitzel", "tikka masala",
                     "butter chicken", "mac and cheese"],
        .snack:     ["snack", "cookie", "cookies", "brownie", "chips", "popcorn", "dip",
                     "hummus", "guacamole", "salsa", "nachos", "bite", "bites",
                     "trail mix", "granola bar", "energy ball", "pastry", "scone",
                     "cupcake", "cake", "pie", "tart", "crumble", "ice cream", "gelato",
                     "sorbet", "pudding", "mousse"]
    ]

    /// Keyword classifier — scans title / description / ingredient names for familiar meal cues.
    /// Returns the slots the recipe plausibly fits; empty if nothing matches, caller then
    /// decides a fallback (we treat empty as "fits lunch + dinner" — the broad middle).
    static func classify(title: String?, description: String?, ingredients: [String]) -> Set<MealSlot> {
        // Whole words only: "pie" must not match "1-inch ginger piece", nor "tart" match "start".
        let text = ([title, description].compactMap { $0 } + ingredients).joined(separator: " ").lowercased()
        let bag = " " + text.split { !$0.isLetter }.joined(separator: " ") + " "
        func has(_ word: String) -> Bool {
            let w = " " + word.split { !$0.isLetter }.joined(separator: " ")
            // Literal: both sides are lowercase plain words; the default contains is far slower.
            return bag.range(of: w + " ", options: .literal) != nil
                || bag.range(of: w + "s ", options: .literal) != nil
        }
        var hits: Set<MealSlot> = []
        for (slot, words) in keywords where words.contains(where: has) {
            hits.insert(slot)
        }
        return hits
    }

    var displayName: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch:     return "Lunch"
        case .dinner:    return "Dinner"
        case .snack:     return "Snack"
        }
    }

    var systemImage: String {
        switch self {
        case .breakfast: return "sunrise"
        case .lunch:     return "sun.max"
        case .dinner:    return "moon.stars"
        case .snack:     return "cup.and.saucer"
        }
    }
}

/// One scheduled cook. Each row = "I want to make recipe X on this date, in this slot."
/// Lives locally in a per-user JSON file + mirrors to `cravecircle.meal_plan` on Supabase.
struct PlannedMeal: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var recipeId: String
    var when: Date
    var slot: MealSlot
    /// UNNotificationRequest identifier we scheduled for this cook. Kept so cancelling the
    /// plan can cancel the local notification too.
    var reminderIdentifier: String?
    var createdAt: Date = Date()
    /// Servings the user plans to cook. Kept on this phone only (the server row has no column).
    var servings: Int? = nil
}

#if DEBUG
enum CraveCircleInvariantChecks {
    static let _runChecks: Void = {
        precondition(Recipe.isSocialImportURL(nil) == false)
        precondition(Recipe.isSocialImportURL("https://www.instagram.com/reel/AbC123/") == true)
        precondition(Recipe.isSocialImportURL("https://tiktok.com/@x/video/1") == true)
        precondition(Recipe.isSocialImportURL("https://cravecircle.cc/recipes/1") == false)
        precondition(AccountRole.user.canPublish == false)
        precondition(AccountRole.creator.canPublish == true)
        precondition(AccountRole.admin.canPublish == true)
    }()
}
#endif
