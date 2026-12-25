//
//  CommunityActions.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Report and Block, the same way everywhere (a comment, a recipe, a person): a native action
//  sheet asks why when reporting, a native alert confirms a block, and a short alert says what
//  happened, including when it didn't work. Attach `.communityActions($request)` to a screen and
//  set `request` from a menu.
//

import SwiftUI

/// What is being reported or blocked.
enum CommunityTarget {
    case comment(RecipeComment)
    case recipe(Recipe)
    case user(handle: String)

    var handle: String? {
        switch self {
        case .comment(let c): c.authorUsername
        case .recipe(let r): r.ownerUsername
        case .user(let h): h
        }
    }

    var noun: String {
        switch self {
        case .comment: "comment"
        case .recipe: "recipe"
        case .user: "account"
        }
    }

    var shownHandle: String { "@" + CommunitySafety.key(handle) }
}

struct CommunityRequest: Identifiable {
    enum Kind { case report, block }
    let kind: Kind
    let target: CommunityTarget
    let id = UUID()
}

extension View {
    func communityActions(_ request: Binding<CommunityRequest?>) -> some View {
        modifier(CommunityActionsModifier(request: request))
    }
}

private struct CommunityActionsModifier: ViewModifier {
    @Binding var request: CommunityRequest?
    @Environment(AppEnvironment.self) private var environment
    @State private var outcome: (title: String, message: String)?

    private func shown(_ kind: CommunityRequest.Kind) -> Binding<Bool> {
        Binding(get: { request?.kind == kind }, set: { if !$0 { request = nil } })
    }

    private var outcomeShown: Binding<Bool> {
        Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } })
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                request.map { "Why are you reporting this \($0.target.noun)?" } ?? "",
                isPresented: shown(.report), titleVisibility: .visible, presenting: request
            ) { req in
                ForEach(CommunityReportReason.allCases) { reason in
                    Button(reason.title) { report(req.target, reason) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { req in
                if case .comment = req.target {
                    Text("It's hidden for you right away, and the CraveCircle team will look at it.")
                } else {
                    Text("The CraveCircle team will look at it.")
                }
            }
            .alert(request.map { "Block \($0.target.shownHandle)?" } ?? "",
                   isPresented: shown(.block), presenting: request) { req in
                Button("Block", role: .destructive) { block(req.target) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("You won't see their recipes or comments any more. They aren't told. You can unblock them in Profile > Blocked accounts.")
            }
            .alert(outcome?.title ?? "", isPresented: outcomeShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(outcome?.message ?? "")
            }
    }

    private func report(_ target: CommunityTarget, _ reason: CommunityReportReason) {
        Haptics.select()
        let (type, id): (AppEnvironment.ReportTargetType, String?) = {
            switch target {
            case .comment(let c): return (.comment, c.id.uuidString)
            case .recipe(let r): return (.recipe, r.id)
            case .user: return (.user, nil)
            }
        }()
        if case .comment(let c) = target {
            withAnimation(AppMotion.snappy) { CommunitySafety.shared.hideComment(c.id) }
        }
        guard !environment.isGuest else {
            let hidden: String = { if case .comment = target { return " It's hidden for you either way." }; return "" }()
            outcome = ("Sign in to send reports", "We need to know who sent a report so we can follow up." + hidden)
            return
        }
        Task {
            var targetId = id
            if targetId == nil, let handle = target.handle {
                targetId = await environment.fetchPublicProfile(username: CommunitySafety.key(handle))?.id
            }
            let sent = await targetId.asyncMap {
                await environment.submitReport(targetType: type, targetId: $0, reason: reason.code)
            } ?? false
            outcome = sent
                ? ("Thanks for telling us", "We'll look at it soon.")
                : ("Couldn't send your report", "Check your connection and try again.")
            if sent { Haptics.success() } else { Haptics.warning() }
        }
    }

    private func block(_ target: CommunityTarget) {
        guard let handle = target.handle else { return }
        Haptics.warning()
        Task {
            let synced = await CommunitySafety.shared.block(handle, environment: environment)
            if !synced && !environment.isGuest {
                outcome = ("Blocked on this phone",
                           "We couldn't save it to your account right now. It stays blocked here, and we'll save it to your account the next time you open CraveCircle.")
            }
        }
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T) async -> T? {
        guard let value = self else { return nil }
        return await transform(value)
    }
}
