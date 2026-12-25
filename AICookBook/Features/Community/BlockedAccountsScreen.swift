//
//  BlockedAccountsScreen.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Profile > Blocked accounts: everyone you blocked, in a plain iOS list. Unblock brings their
//  recipes and comments back.
//

import SwiftUI

struct BlockedAccountsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    private var safety: CommunitySafety { CommunitySafety.shared }

    var body: some View {
        List {
            if safety.blockedHandles.isEmpty {
                Text("You haven't blocked anyone. To block someone, long-press their comment or open their profile.")
                    .font(AppFont.body(15))
                    .foregroundStyle(AppTheme.textSecondary)
                    .frame(minHeight: 44, alignment: .leading)
            } else {
                Section {
                    ForEach(safety.blockedHandles, id: \.self) { handle in
                        HStack {
                            Text("@\(handle)")
                                .font(AppFont.body(16, weight: .medium))
                                .foregroundStyle(AppTheme.textPrimary)
                            Spacer()
                            Button("Unblock") {
                                Haptics.select()
                                Task { await safety.unblock(handle, environment: environment) }
                            }
                            .font(AppFont.body(15, weight: .semibold))
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Unblock @\(handle)")
                        }
                        .frame(minHeight: 44)
                    }
                } footer: {
                    Text("Blocked people aren't told. Unblock to see their recipes and comments again.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .doodleScreenBackground()
        .navigationTitle("Blocked accounts")
        .navigationBarTitleDisplayMode(.inline)
        .tint(AppTheme.accentInk)
    }
}
