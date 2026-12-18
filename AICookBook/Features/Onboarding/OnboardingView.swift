//
// ==============================================================================
// CRAVECIRCLE iOS - CODE REVIEW REFERENCE
// FILE: OnboardingView.swift
// ==============================================================================
//
// 1. PURPOSE:
//    First-run questions. Every answer is used to shape what the person sees.
//
// 2. ARCHITECTURAL ROLE:
//    Collects an `OnboardingAnswers` value and hands it to
//    `AppEnvironment.applyOnboardingAnswers`, which turns each answer into a rule
//    (diet, allergens), a feed order (cuisines, goals), a how-to (habits) or a setting
//    (language, Indian names).
//
// 3. MENTOR EXPLANATION (15-Second Verbal Summary):
//    "Seven screens: a welcome with dishes changing every 2 seconds, five questions that each
//    say what they change, and a last screen showing three dishes picked from the answers.
//    The same screens edit the answers later from Profile."
//
// ==============================================================================
//

import SwiftUI
import Translation

struct OnboardingView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Profile › Your cooking preferences: start at the first question, prefilled, and save at the end.
    var editing = false
    var onCompletion: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil

    @State private var step: Step
    @State private var answers = OnboardingAnswers()
    @State private var loaded = false
    @State private var picks: [(recipe: Recipe, reasons: [String])] = []
    @State private var isTransitioning = false
    @State private var heroIndex = 0
    @State private var showConditions = false

    init(editing: Bool = false, onCompletion: (() -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        self.editing = editing
        self.onCompletion = onCompletion
        self.onCancel = onCancel
        _step = State(initialValue: editing ? .diet : .welcome)
    }

    var body: some View {
        VStack(spacing: 0) {
            if step.isQuestion {
                topBar
                    .padding(.horizontal, AppSpacing.lg)
                    .padding(.top, AppSpacing.sm)
            }
            Group {
                switch step {
                case .welcome:  welcome
                case .diet:     dietStep
                case .cuisines: cuisinesStep
                case .goals:    goalsStep
                case .sources:  sourcesStep
                case .language: languageStep
                case .ready:    readyStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(
                reduceMotion
                    ? .opacity
                    : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                  removal: .move(edge: .leading).combined(with: .opacity))
            )
        }
        .disabled(isTransitioning)
        .background(AppScreenBackground())
        .onAppear {
            guard !loaded else { return }
            loaded = true
            // Editing starts from what is saved; a first run starts from the phone's settings.
            answers = environment.onboardingAnswers
            // Allergies are never pre-ticked on a first run: the person picks each one.
            // Editing from Profile shows the saved ones so they can be changed.
            if !editing { answers.allergens = [] }
        }
        .sheet(isPresented: $showConditions) {
            NavigationStack {
                HealthConditionsScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showConditions = false }
                        }
                    }
            }
        }
    }

    // MARK: - Top bar (back, progress, close)

    private var topBar: some View {
        HStack(spacing: 12) {
            if step != .diet || !editing {
                circleButton("chevron.left", label: "Back") { goBack() }
            }
            HStack(spacing: 6) {
                ForEach(1...Step.questionCount, id: \.self) { i in
                    Capsule()
                        .fill(i <= step.questionNumber ? AppTheme.accent : AppTheme.hairline)
                        .frame(height: 5)
                }
            }
            .animation(reduceMotion ? nil : AppMotion.smooth, value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Question \(step.questionNumber) of \(Step.questionCount)")
            if let onCancel {
                circleButton("xmark", label: editing ? "Close without saving" : "Close onboarding preview", action: onCancel)
            }
        }
    }

    private func circleButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
                .frame(width: 44, height: 44)
                .background(AppTheme.surface, in: Circle())
                .overlay(Circle().stroke(AppTheme.hairline, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    // MARK: - 1 · Welcome (dishes change every 2 seconds)

    private static let heroDishes: [(image: String, name: String)] = [
        ("recipe_paneer_butter_masala", "Paneer Butter Masala"),
        ("recipe_masala_dosa", "Masala Dosa"),
        ("recipe_pav_bhaji", "Pav Bhaji"),
        ("recipe_biryani", "Biryani"),
        ("recipe_chole_bhature", "Chole Bhature"),
        ("recipe_palak_paneer", "Palak Paneer"),
        ("recipe_margherita_pizza", "Margherita Pizza"),
        ("recipe_gulab_jamun", "Gulab Jamun")
    ]

    private var welcome: some View {
        let dish = Self.heroDishes[heroIndex % Self.heroDishes.count]
        return GeometryReader { geo in
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    ZStack(alignment: .bottomLeading) {
                        Image(dish.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height * 0.68)
                            .clipped()
                            .id(dish.image)
                            .transition(.opacity)
                            .accessibilityLabel(dish.name)
                        LinearGradient(
                            stops: [.init(color: AppTheme.background.opacity(0), location: 0.45),
                                    .init(color: AppTheme.background, location: 1)],
                            startPoint: .top, endPoint: .bottom)
                            .allowsHitTesting(false)
                        Text(dish.name)
                            .font(AppFont.body(13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.45), in: Capsule())
                            .id("name-" + dish.image)
                            .transition(.opacity)
                            .padding(.leading, AppSpacing.lg)
                            .padding(.bottom, 120)
                            .accessibilityHidden(true)
                    }
                    .frame(height: geo.size.height * 0.68)
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea(edges: .top)

                VStack(alignment: .leading, spacing: 12) {
                    // The same wordmark as the Home header.
                    HStack(spacing: 8) {
                        BrandMark()
                        Text("CraveCircle")
                            .font(AppFont.serif(24, weight: .bold))
                            .italic()
                            .foregroundStyle(AppTheme.textPrimary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("CraveCircle")
                    Text("Every recipe you save, ready to cook.")
                        .font(AppFont.display(32, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Turn reels and photos into clean recipes, then cook step by step, hands-free.")
                        .font(AppFont.body(16))
                        .foregroundStyle(AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 4) {
                        primaryButton("Get started") { advance(to: .diet) }
                        if environment.showPreAuthOnboarding {
                            Button {
                                Haptics.tap()
                                environment.skipPreAuthOnboarding()
                            } label: {
                                Text("I have an account · Sign in")
                                    .font(AppFont.body(15, weight: .semibold))
                                    .foregroundStyle(AppTheme.textSecondary)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, AppSpacing.lg)
                .padding(.bottom, AppSpacing.md)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let onCancel {
                circleButton("xmark", label: "Close onboarding preview", action: onCancel)
                    .padding(.trailing, AppSpacing.lg)
                    .padding(.top, AppSpacing.sm)
            }
        }
        .background(AppTheme.background.ignoresSafeArea())
        // A new dish every 2 seconds, cross-faded. Reduce Motion keeps the first dish still.
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.7)) { heroIndex += 1 }
            }
        }
    }

    // MARK: - 2 · Diet and allergies

    private var dietStep: some View {
        questionPage(
            title: "What do you eat?",
            subtitle: "We only show dishes that fit.",
            note: dietNote,
            primary: "Continue",
            primaryDisabled: answers.eating == nil,
            next: .cuisines
        ) {
            VStack(spacing: 8) {
                ForEach(EatingStyle.allCases) { style in
                    optionRow(title: style.title, detail: style.detail, selected: answers.eating == style) {
                        Circle().fill(Color(hex: style.dotHex)).frame(width: 12, height: 12)
                    } action: {
                        Haptics.select()
                        withAnimation(AppMotion.snappy) { answers.eating = style }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Allergic to anything?")
                    .font(AppFont.body(17, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                ChipFlow(spacing: 8) {
                    ForEach(Allergen.allCases) { allergen in
                        chip(allergen.title, selected: answers.allergens.contains(allergen)) {
                            toggle(allergen, in: &answers.allergens)
                        }
                    }
                }
                Button {
                    Haptics.tap()
                    showConditions = true
                } label: {
                    Text(conditionLinkTitle)
                        .font(AppFont.body(15, weight: .semibold))
                        .foregroundStyle(AppTheme.brand)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, AppSpacing.sm)
        }
    }

    private var conditionLinkTitle: String {
        let count = environment.healthProfile.conditionCount
        return count == 0 ? "Add a health condition (diabetes, BP…)" : "Health conditions · \(count) on"
    }

    /// Says exactly what this answer will do.
    private var dietNote: String {
        let diet: String? = switch answers.eating {
        case .vegetarian?: "Dishes with meat, fish or egg"
        case .eggetarian?: "Dishes with meat or fish"
        case .vegan?: "Dishes with anything animal"
        default: nil
        }
        let allergens = Allergen.allCases.filter { answers.allergens.contains($0) }.map { $0.title.lowercased() }
        let allergy = allergens.isEmpty ? nil : "anything with \(listed(allergens, joiner: "or"))"
        switch (diet, allergy) {
        case let (d?, a?): return "\(d), and \(a), will never show up. Kept on this phone."
        case let (d?, nil): return "\(d) will never show up. Kept on this phone."
        case let (nil, a?): return "\(a.prefix(1).uppercased() + a.dropFirst()) will never show up. Kept on this phone."
        default: return answers.eating == nil ? "Pick one to continue. Allergies are optional."
                                              : "Everything is in. Add an allergy to leave dishes out."
        }
    }

    // MARK: - 3 · Cuisines

    /// Big photo tiles for the cuisines most people here pick; chips for the rest.
    private static let photoCuisines: [(id: String, image: String)] = [
        ("indian", "recipe_palak_paneer"),
        ("streetfood", "recipe_pav_bhaji")
    ]

    private var cuisinesStep: some View {
        let others = RecommendationEngine.cuisines.filter { c in !Self.photoCuisines.contains { $0.id == c.id } }
        return questionPage(
            title: "What do you love to cook?",
            subtitle: "Pick as many as you like.",
            note: cuisineNote,
            primary: answers.cuisines.isEmpty ? "Pick at least one" : "Continue · \(answers.cuisines.count) picked",
            primaryDisabled: answers.cuisines.isEmpty,
            next: .goals
        ) {
            HStack(spacing: 10) {
                ForEach(Self.photoCuisines, id: \.id) { tile in
                    cuisineTile(id: tile.id, image: tile.image)
                }
            }
            ChipFlow(spacing: 8) {
                ForEach(others, id: \.id) { c in
                    chip(c.label, selected: answers.cuisines.contains(c.id), large: true) {
                        toggle(c.id, in: &answers.cuisines)
                    }
                }
            }
        }
    }

    private func cuisineLabel(_ id: String) -> String {
        RecommendationEngine.cuisines.first { $0.id == id }?.label ?? id
    }

    private func cuisineTile(id: String, image: String) -> some View {
        let on = answers.cuisines.contains(id)
        return Button {
            toggle(id, in: &answers.cuisines)
        } label: {
            ZStack(alignment: .bottomLeading) {
                Image(image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 112)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                Text(cuisineLabel(id))
                    .font(AppFont.body(16, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(on ? AppTheme.onAccent : .white, on ? AppTheme.accent : .clear)
                    .padding(8)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(on ? AppTheme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(cuisineLabel(id))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var cuisineNote: String {
        let picked = RecommendationEngine.cuisines.filter { answers.cuisines.contains($0.id) }.map(\.label)
        guard !picked.isEmpty else { return "Your picks come first on Home and Discover." }
        return "\(listed(picked)) dishes come first on Home and Discover."
    }

    // MARK: - 4 · Goals

    private var goalsStep: some View {
        questionPage(
            title: "What should we help with?",
            subtitle: "Pick up to 3. Each one changes what you see.",
            note: nil,
            primary: answers.goals.isEmpty ? "Skip" : "Continue · \(answers.goals.count) picked",
            primaryDisabled: false,
            next: .sources
        ) {
            VStack(spacing: 8) {
                ForEach(CookingGoal.allCases) { goal in
                    let on = answers.goals.contains(goal)
                    optionRow(title: goal.title, detail: goal.effect, selected: on,
                              dimmed: !on && answers.goals.count >= 3) {
                        Image(systemName: goal.symbol).font(.system(size: 18, weight: .semibold))
                    } action: {
                        guard on || answers.goals.count < 3 else {
                            Haptics.warning()
                            return
                        }
                        toggle(goal, in: &answers.goals)
                    }
                }
            }
        }
    }

    // MARK: - 5 · Where recipes come from

    private var sourcesStep: some View {
        questionPage(
            title: "Where do you find recipes?",
            subtitle: "We'll show you the fastest way to save them.",
            note: answers.habits.isEmpty ? nil
                : "You'll get the \"\(RecipeHabit.primary(of: answers.habits).howTo.title)\" how-to at the end.",
            primary: answers.habits.isEmpty ? "Skip" : "Continue",
            primaryDisabled: false,
            next: .language
        ) {
            VStack(spacing: 8) {
                ForEach(RecipeHabit.allCases) { habit in
                    optionRow(title: habit.title, detail: habit.detail, selected: answers.habits.contains(habit)) {
                        Image(systemName: habit.symbol).font(.system(size: 18, weight: .semibold))
                    } action: {
                        toggle(habit, in: &answers.habits)
                    }
                }
            }
        }
    }

    // MARK: - 6 · Language and Indian names

    private var languageStep: some View {
        questionPage(
            title: "Your recipe language",
            subtitle: "Every recipe you save arrives written in this language, whatever language the reel or site was in.",
            note: "Title, ingredients, steps, cook mode and your grocery list. Change it anytime in Profile.",
            primary: editing ? "Save" : "Show my kitchen",
            primaryDisabled: false,
            next: .ready
        ) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: dynamicTypeSize.isAccessibilitySize ? 2 : 3), spacing: 8) {
                ForEach(AppLanguage.allCases) { lang in
                    let on = answers.language == lang.rawValue
                    Button {
                        Haptics.select()
                        withAnimation(AppMotion.snappy) { answers.language = lang.rawValue }
                    } label: {
                        VStack(spacing: 1) {
                            Text(lang.nativeName).font(AppFont.body(16, weight: on ? .bold : .semibold))
                            if lang != .english {
                                Text(lang.name).font(AppFont.body(11))
                                    .foregroundStyle(on ? AppTheme.onAccent.opacity(0.75) : AppTheme.textSecondary)
                            }
                        }
                        .foregroundStyle(on ? AppTheme.onAccent : AppTheme.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(on ? AppTheme.accent : AppTheme.surface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(on ? .clear : AppTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(lang.name)
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            // Haldi instead of turmeric only changes English text, so it only shows for English.
            if answers.language == AppLanguage.english.rawValue {
                indianNamesCard
                    .transition(.opacity)
            }
        }
        // Download the picked language to the phone (iOS asks), so recipes can still be put in it
        // when no CraveCircle server answers.
        .translationTask(OnDeviceTranslator.configuration(for: AppLanguage(rawValue: answers.language) ?? .english)) { session in
            try? await session.prepareTranslation()
        }
    }

    private var indianNamesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(get: { answers.indianNames },
                                 set: { on in Haptics.select(); withAnimation(AppMotion.snappy) { answers.indianNames = on } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Indian ingredient names")
                        .font(AppFont.body(16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    Text("The names you use at home")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
            .tint(AppTheme.brand)
            HStack(spacing: 10) {
                namesPreview(label: "OFF", lines: ["1 tsp turmeric", "2 green chillies", "½ cup curd", "250 g okra"],
                             active: !answers.indianNames)
                namesPreview(label: "ON", lines: ["1 tsp haldi", "2 hari mirch", "½ cup dahi", "250 g bhindi"],
                             active: answers.indianNames)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(answers.indianNames ? "Example: 1 teaspoon haldi, 2 hari mirch" : "Example: 1 teaspoon turmeric, 2 green chillies")
        }
        .padding(16)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
    }

    private func namesPreview(label: String, lines: [String], active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(AppFont.label(11, weight: .bold))
                .foregroundStyle(active ? AppTheme.brand : AppTheme.textTertiary)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(AppFont.body(14, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? AppTheme.textPrimary : AppTheme.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(active ? AppTheme.textTertiary : .clear, lineWidth: 1))
    }

    // MARK: - 7 · Made for you

    private var readyStep: some View {
        let howTo = RecipeHabit.primary(of: answers.habits).howTo
        let wantsTry = answers.habits.isEmpty || answers.habits.contains(.social) || answers.goals.contains(.organize)
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: AppSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("YOUR KITCHEN IS READY")
                            .font(AppFont.label(13, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(AppTheme.brand)
                        Text("Start with these")
                            .font(AppFont.display(30, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        Text("Picked from your answers.")
                            .font(AppFont.body(15))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    .padding(.top, AppSpacing.lg)

                    VStack(spacing: 12) {
                        ForEach(picks, id: \.recipe.id) { pick in
                            pickRow(pick.recipe, reasons: pick.reasons)
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(howTo.title)
                            .font(AppFont.body(16, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(Array(howTo.steps.enumerated()), id: \.offset) { _, s in
                                VStack(spacing: 6) {
                                    Image(systemName: s.symbol)
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .frame(width: 40, height: 40)
                                        .background(AppTheme.accentSoft, in: Circle())
                                    Text(s.text)
                                        .font(AppFont.body(12))
                                        .foregroundStyle(AppTheme.textSecondary)
                                        .multilineTextAlignment(.center)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(16)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AppTheme.hairline, lineWidth: 1))
                }
                .padding(.horizontal, AppSpacing.lg)
            }
            VStack(spacing: 4) {
                primaryButton("Start cooking") { finish(thenImport: false) }
                if wantsTry {
                    Button {
                        finish(thenImport: true)
                    } label: {
                        Text("Save my first reel now")
                            .font(AppFont.body(15, weight: .semibold))
                            .foregroundStyle(AppTheme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Change your answers anytime in Profile.")
                    .font(AppFont.body(12))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .padding(.horizontal, AppSpacing.lg)
            .padding(.bottom, AppSpacing.md)
            .padding(.top, AppSpacing.sm)
        }
    }

    private func pickRow(_ recipe: Recipe, reasons: [String]) -> some View {
        HStack(spacing: 12) {
            RecipeCoverImage(recipe: recipe)
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(recipe.title)
                    .font(AppFont.body(17, weight: .bold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .lineLimit(2)
                if let time = recipe.totalTimeText {
                    Text("\(time) · Serves \(recipe.servings ?? 2)")
                        .font(AppFont.body(13))
                        .foregroundStyle(AppTheme.textSecondary)
                }
                ChipFlow(spacing: 6) {
                    ForEach(reasons, id: \.self) { reason in
                        let diet = EatingStyle.allCases.contains { $0.chip == reason }
                        Text(reason)
                            .font(AppFont.body(12, weight: .semibold))
                            .foregroundStyle(diet ? Color(light: Color(hex: "1E6B3D"), dark: Color(hex: "9BD3A7"))
                                                  : AppTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(diet ? Color(light: Color(hex: "E2F1E6"), dark: Color(hex: "233127"))
                                             : AppTheme.accentSoft, in: Capsule())
                            .fixedSize()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Shared pieces

    /// Title, subtitle, the choices (scrolling), a line saying what the answer changes, and the button.
    @ViewBuilder
    private func questionPage<Content: View>(
        title: String,
        subtitle: String,
        note: String?,
        primary: String,
        primaryDisabled: Bool,
        next: Step,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(AppFont.display(30, weight: .bold))
                            .foregroundStyle(AppTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle)
                            .font(AppFont.body(15))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                    content()
                }
                .padding(.horizontal, AppSpacing.lg)
                .padding(.top, AppSpacing.md)
                .padding(.bottom, AppSpacing.md)
            }
            VStack(alignment: .leading, spacing: 12) {
                if let note {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(note)
                            .font(AppFont.body(13))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(AppTheme.textSecondary)
                    .contentTransition(.opacity)
                }
                primaryButton(primary, disabled: primaryDisabled) {
                    if next == .ready && editing {
                        environment.applyOnboardingAnswers(answers, finish: false)
                        Haptics.success()
                        onCompletion?()
                    } else {
                        advance(to: next)
                    }
                }
            }
            .padding(.horizontal, AppSpacing.lg)
            .padding(.bottom, AppSpacing.md)
            .padding(.top, AppSpacing.sm)
        }
    }

    private func optionRow<Icon: View>(title: String, detail: String, selected: Bool, dimmed: Bool = false,
                                       @ViewBuilder icon: () -> Icon, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                icon()
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(AppFont.body(16, weight: selected ? .bold : .semibold))
                    Text(detail)
                        .font(AppFont.body(13))
                        .foregroundStyle(selected ? AppTheme.onAccent.opacity(0.7) : AppTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(selected ? AppTheme.accent : AppTheme.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(selected ? .clear : AppTheme.hairline, lineWidth: 1))
            .opacity(dimmed ? 0.45 : 1)
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(dimmed ? "Three goals already picked. Remove one first." : "")
    }

    private func chip(_ title: String, selected: Bool, large: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.body(large ? 15 : 14, weight: selected ? .bold : .semibold))
                .foregroundStyle(selected ? AppTheme.onAccent : AppTheme.textPrimary)
                .padding(.horizontal, large ? 16 : 14)
                .frame(minHeight: 44)
                .background(selected ? AppTheme.accent : AppTheme.surface, in: Capsule())
                .overlay(Capsule().stroke(selected ? .clear : AppTheme.hairline, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func primaryButton(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.body(17, weight: .bold))
                .foregroundStyle(AppTheme.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(disabled ? AppTheme.accent.opacity(0.4) : AppTheme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(disabled)
    }

    private func toggle<T: Hashable>(_ value: T, in set: inout Set<T>) {
        Haptics.select()
        withAnimation(AppMotion.snappy) {
            if set.contains(value) { set.remove(value) } else { set.insert(value) }
        }
    }

    /// "Indian", "Indian and Chinese", "Indian, Street food and Chinese".
    private func listed(_ items: [String], joiner: String = "and") -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " \(joiner) " + items.last!
        }
    }

    // MARK: - Navigation

    private func advance(to next: Step) {
        guard !isTransitioning else { return }
        Haptics.tap()
        if next == .ready { picks = environment.onboardingPicks(for: answers) }
        transition(to: next)
    }

    private func goBack() {
        guard !isTransitioning, let previous = Step(rawValue: step.rawValue - 1) else { return }
        if editing && previous == .welcome { onCancel?(); return }
        Haptics.tap()
        transition(to: previous)
    }

    private func transition(to next: Step) {
        isTransitioning = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { step = next }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 250))
            isTransitioning = false
        }
    }

    private func finish(thenImport: Bool) {
        Haptics.success()
        environment.applyOnboardingAnswers(answers, finish: true)
        if thenImport { environment.pendingImportRequest = true }
        onCompletion?()
    }
}

// MARK: - Steps

private extension OnboardingView {
    enum Step: Int, Hashable {
        case welcome, diet, cuisines, goals, sources, language, ready

        static let questionCount = 5
        var isQuestion: Bool { (1...Self.questionCount).contains(rawValue) }
        var questionNumber: Int { min(max(rawValue, 0), Self.questionCount) }
    }
}
