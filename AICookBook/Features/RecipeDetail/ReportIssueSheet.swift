//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: ReportIssueSheet.swift
// ==============================================================================
//
// 1. PURPOSE:
//    Modal presentation sheet for ReportIssueSheet.
//
// 2. ARCHITECTURAL ROLE:
//    Provides focused modal user interactions, form inputs, and state updates.
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "ReportIssueSheet is presented modally to capture user input and update shared application state."
//
// ==============================================================================
//

import PhotosUI
import SwiftUI

/// The reasons on the one Report sheet (owner call 2026-12-25: "Report recipe" and "Report Issue"
/// were two buttons doing one job). Pick any number. Recipe mistakes go to the team's feedback
/// inbox; the community reasons also go to the moderation queue, and only show on someone
/// else's recipe (Apple asks for a way to report what other people post).
enum RecipeReportReason: String, CaseIterable, Identifiable {
    case wrongNutrition, wrongIngredients, wrongSteps, offensive, spam, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wrongNutrition: "Wrong nutrition"
        case .wrongIngredients: "Wrong or missing ingredients"
        case .wrongSteps: "Wrong or missing steps"
        case .offensive: "Offensive or inappropriate"
        case .spam: "Spam or not about food"
        case .other: "Something else"
        }
    }

    /// The moderation-queue code, for the reasons the community team acts on.
    var communityCode: String? {
        switch self {
        case .offensive: "harassment"
        case .spam: "spam"
        default: nil
        }
    }

    static func options(isOwnRecipe: Bool) -> [RecipeReportReason] {
        allCases.filter { !isOwnRecipe || $0.communityCode == nil }
    }

    /// The one code sent to the moderation queue (harassment wins over spam), or nil.
    static func communityCode(for picked: Set<RecipeReportReason>, isOwnRecipe: Bool) -> String? {
        guard !isOwnRecipe else { return nil }
        return allCases.filter { picked.contains($0) }.compactMap(\.communityCode).first
    }

    /// Picked reasons in the order the sheet lists them.
    static func titles(_ picked: Set<RecipeReportReason>) -> [String] {
        allCases.filter { picked.contains($0) }.map(\.title)
    }
}

/// What a recipe report stores: the user's words, who sent them, and the recipe they were looking at.
enum RecipeReport {
    static let maxPhotos = 3

    struct Payload: Codable, Equatable {
        var note: String
        /// All picked reasons joined, kept for reports sent before several could be picked.
        var reason: String?
        var reasons: [String]?
        /// First photo, kept for older reports; `photos` holds them all.
        var photo: String?
        var photos: [String]?
        var reporter: String?
        var reporterId: String?
        var recipe: Recipe

        var allReasons: [String] {
            if let reasons, !reasons.isEmpty { return reasons }
            return reason.map { [$0] } ?? []
        }

        var allPhotos: [String] {
            if let photos, !photos.isEmpty { return photos }
            return photo.map { [$0] } ?? []
        }
    }

    static func content(note: String, reasons: [String], photos: [String], reporter: String?, reporterId: String?, recipe: Recipe) -> String {
        let payload = Payload(note: note, reason: reasons.joined(separator: ", "), reasons: reasons,
                              photo: photos.first, photos: photos.isEmpty ? nil : photos,
                              reporter: reporter, reporterId: reporterId, recipe: recipe)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return note
    }

    static func parse(_ content: String?) -> Payload? {
        guard let content, let data = content.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: data)
    }
}

// MARK: - SwiftUI View Component
/// The one Report sheet: tick what's wrong (any number), add photos, say more, send.
struct ReportIssueSheet: View {
    let recipe: Recipe
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    @State private var issueText = ""
    @State private var picked: Set<RecipeReportReason> = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var photos: [String] = []
    @State private var isSubmitting = false
    @State private var showSuccess = false
    @State private var errorMessage: String?

    private var isOwn: Bool { environment.isOwner(of: recipe) }
    private var canSend: Bool {
        !isSubmitting && (!picked.isEmpty || !issueText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Group {
                if showSuccess { sentView } else { form }
            }
            .background(AppScreenBackground())
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
    }

    private var sentView: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.green)
            Text("Report sent")
                .font(AppFont.display(24, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Thanks for telling us. We'll look at \"\(recipe.title)\".")
                .font(AppFont.body(16))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What's wrong?")
                        .font(AppFont.display(24, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("Pick all that apply.")
                        .font(AppFont.body(15))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                reasonList
                photoSection
                noteField
                if let errorMessage {
                    Text(errorMessage)
                        .font(AppFont.body(14, weight: .medium))
                        .foregroundStyle(AppTheme.destructive)
                }
                sendButton
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var reasonList: some View {
        VStack(spacing: 0) {
            let options = RecipeReportReason.options(isOwnRecipe: isOwn)
            ForEach(Array(options.enumerated()), id: \.element) { index, item in
                if index > 0 { Divider().padding(.leading, 50) }
                reasonRow(item)
            }
        }
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func reasonRow(_ item: RecipeReportReason) -> some View {
        let on = picked.contains(item)
        return Button {
            Haptics.select()
            if on { picked.remove(item) } else { picked.insert(item) }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? AppTheme.accent : AppTheme.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                Text(item.title)
                    .font(AppFont.body(16, weight: .medium))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var photoSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(photos.enumerated()), id: \.offset) { index, photo in
                    photoThumb(photo, index: index)
                }
                if photos.count < RecipeReport.maxPhotos {
                    PhotosPicker(selection: $photoItems,
                                 maxSelectionCount: RecipeReport.maxPhotos - photos.count,
                                 matching: .images) {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.badge.plus")
                                .font(.system(size: 22))
                            Text(photos.isEmpty ? "Add photos" : "Add more")
                                .font(AppFont.body(12, weight: .semibold))
                        }
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 84, height: 84)
                        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AppTheme.hairline, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(.plain)
                    .onChange(of: photoItems) { _, items in addPhotos(items) }
                }
            }
        }
    }

    private func photoThumb(_ photo: String, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            DecodedPhoto(data: Data(base64Encoded: photo), maxPixels: 300) { photo in
                photo.resizable().scaledToFill()
            } placeholder: {
                AppTheme.surfaceElevated
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Button {
                Haptics.tap()
                withAnimation(AppMotion.snappy) { _ = photos.remove(at: index) }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
            }
            .padding(4)
            .accessibilityLabel("Remove photo")
        }
    }

    private var noteField: some View {
        TextField("Tell us more (optional)", text: $issueText, axis: .vertical)
            .lineLimit(3...6)
            .font(AppFont.body(16))
            .padding(14)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private var sendButton: some View {
        Button(action: submitReport) {
            HStack(spacing: 8) {
                if isSubmitting { ProgressView().tint(AppTheme.onBrand) }
                Text(isSubmitting ? "Sending…" : "Send report")
                    .font(AppFont.body(17, weight: .bold))
            }
            .foregroundStyle(AppTheme.onBrand)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(AppTheme.brand, in: Capsule())
            .opacity(canSend ? 1 : 0.4)
        }
        .buttonStyle(PressableStyle())
        .disabled(!canSend)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !showSuccess {
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(AppTheme.surfaceElevated, in: Circle())
                        .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 0.8))
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Close")
            }
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        Task {
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let jpeg = ImageDownscale.jpeg(from: data, maxPixel: 720, quality: 0.5)?.base64EncodedString()
                else { continue }
                await MainActor.run {
                    if photos.count < RecipeReport.maxPhotos { photos.append(jpeg) }
                }
            }
        }
    }

    private func submitReport() {
        guard canSend else { return }
        guard environment.requireRealSessionOrPrompt(reason: .report) else { return }
        let note = issueText.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasons = RecipeReportReason.titles(picked)
        let community = RecipeReportReason.communityCode(for: picked, isOwnRecipe: isOwn)
        isSubmitting = true
        errorMessage = nil
        let content = RecipeReport.content(
            note: note.isEmpty ? reasons.joined(separator: ", ") : note,
            reasons: reasons,
            photos: photos,
            reporter: environment.currentUser?.username,
            reporterId: environment.currentUser?.id,
            recipe: recipe
        )
        Task {
            var sent = true
            do {
                try await environment.submitFeedback(type: "recipe_report", content: content,
                                                     handle: environment.currentUser?.username)
            } catch {
                sent = false
            }
            if let community {
                let queued = await environment.submitReport(targetType: .recipe, targetId: recipe.id,
                                                            reason: community, note: note.isEmpty ? nil : note)
                sent = sent || queued
            }
            await MainActor.run {
                if sent {
                    Haptics.success()
                    withAnimation(.spring()) { showSuccess = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { dismiss() }
                } else {
                    isSubmitting = false
                    errorMessage = "Couldn't send the report. Check your connection and try again."
                    Haptics.warning()
                }
            }
        }
    }
}

// MARK: - SwiftUI View Component
struct AdminRecipeReportsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var reports: [AdminFeedback] = []
    @State private var loaded = false
    @State private var loadError: String?

    var body: some View {
        List {
            if !loaded {
                ProgressView()
            } else if let loadError {
                ContentUnavailableView("Couldn't load reports",
                                       systemImage: "wifi.exclamationmark",
                                       description: Text(loadError))
            } else if reports.isEmpty {
                ContentUnavailableView("No recipe reports",
                                       systemImage: "exclamationmark.bubble",
                                       description: Text("When someone reports a recipe, their note and the recipe show up here."))
            } else {
                ForEach(reports) { row in
                    NavigationLink {
                        RecipeReportDetail(row: row)
                    } label: {
                        reportRow(row)
                    }
                }
            }
        }
        .navigationTitle("Recipe Reports")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reportRow(_ row: AdminFeedback) -> some View {
        let payload = RecipeReport.parse(row.content)
        return VStack(alignment: .leading, spacing: 4) {
            Text(payload?.recipe.title ?? "Recipe report")
                .font(AppFont.body(16, weight: .semibold))
                .foregroundStyle(AppTheme.textPrimary)
            Text(payload.map { $0.allReasons.joined(separator: ", ") } ?? "Recipe report")
                .font(AppFont.body(13, weight: .semibold))
                .foregroundStyle(AppTheme.textSecondary)
            Text(payload?.note ?? row.content ?? "")
                .font(AppFont.body(14))
                .foregroundStyle(AppTheme.textSecondary)
                .lineLimit(2)
            Text([payload?.reporter ?? row.userHandle, row.createdAt].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(AppFont.body(12))
                .foregroundStyle(AppTheme.textTertiary)
        }
        .padding(.vertical, 4)
    }

    private func reload() async {
        do {
            let rows = try await environment.fetchRecipeReports()
            await MainActor.run {
                reports = rows
                loadError = nil
                loaded = true
            }
        } catch {
            await MainActor.run {
                loadError = "Check the kitchen server, then pull to refresh."
                loaded = true
            }
        }
    }
}

// MARK: - SwiftUI View Component
struct RecipeReportDetail: View {
    let row: AdminFeedback
    @Environment(AppEnvironment.self) private var environment

    private var payload: RecipeReport.Payload? { RecipeReport.parse(row.content) }

    /// The live library copy when we already have it, otherwise the snapshot that was reported.
    private var recipe: Recipe? {
        guard let payload else { return nil }
        return environment.recipes.first { $0.id == payload.recipe.id } ?? payload.recipe
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let payload {
                    if !payload.allReasons.isEmpty {
                        Text(payload.allReasons.joined(separator: " · "))
                            .font(AppFont.body(13, weight: .bold))
                            .foregroundStyle(AppTheme.accentInk)
                    }
                    Text(payload.note)
                        .font(AppFont.body(17))
                        .foregroundStyle(AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(payload.allPhotos.enumerated()), id: \.offset) { _, photo in
                        DecodedPhoto(data: Data(base64Encoded: photo), maxPixels: ImagePipeline.fullPixels) { image in
                            image
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 240)
                                .clipShape(RoundedRectangle(cornerRadius: AppRadius.card, style: .continuous))
                        } placeholder: {
                            EmptyView()
                        }
                    }

                    Text([payload.reporter ?? row.userHandle, row.createdAt].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)

                    if let recipe {
                        NavigationLink {
                            RecipeDetailScreen(recipe: recipe)
                        } label: {
                            Text("Open \(recipe.title)")
                                .font(AppFont.body(16, weight: .bold))
                                .foregroundStyle(AppTheme.onBrand)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(AppTheme.brand, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        if let source = recipe.sourceUrl, !source.isEmpty {
                            Text(source)
                                .font(AppFont.body(13))
                                .foregroundStyle(AppTheme.textSecondary)
                        }

                        Text("Ingredients")
                            .font(AppFont.body(13, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                        ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { _, group in
                            if let name = group.groupName, !name.isEmpty {
                                Text(name).font(AppFont.body(14, weight: .semibold))
                            }
                            ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                                Text(item).font(AppFont.body(15))
                            }
                        }

                        Text("Steps")
                            .font(AppFont.body(13, weight: .bold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .padding(.top, 8)
                        ForEach(recipe.directions.sorted { $0.stepIndex < $1.stepIndex }, id: \.stepIndex) { step in
                            Text("\(step.stepIndex). \(step.text)")
                                .font(AppFont.body(15))
                        }
                    }
                } else {
                    Text(row.content ?? "")
                        .font(AppFont.body(16))
                }
            }
            .padding(20)
        }
        .background(AppScreenBackground())
        .navigationTitle(payload?.recipe.title ?? "Report")
        .navigationBarTitleDisplayMode(.inline)
    }
}
