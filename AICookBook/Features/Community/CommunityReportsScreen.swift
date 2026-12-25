//
//  CommunityReportsScreen.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Admin tools > Community reports: every open report on a comment, recipe or person (and every
//  block, which files a report too), newest first. Delete a reported comment, disable an account,
//  or mark the report handled. App Store guideline 1.2 expects reports to be acted on quickly.
//

import SwiftUI

struct CommunityReportsScreen: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var reports: [SupabaseData.CommunityReportRow]?
    @State private var commentTexts: [String: String] = [:]
    @State private var failed = false

    var body: some View {
        List {
            if let reports {
                if reports.isEmpty {
                    Text("No open reports.")
                        .font(AppFont.body(15))
                        .foregroundStyle(AppTheme.textSecondary)
                        .frame(minHeight: 44, alignment: .leading)
                }
                ForEach(reports) { report in
                    row(report)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Handled") { close(report) }.tint(.green)
                        }
                }
            } else if failed {
                Text("Couldn't load reports. Pull to try again.")
                    .font(AppFont.body(15))
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .doodleScreenBackground()
        .navigationTitle("Community reports")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .tint(AppTheme.accentInk)
    }

    private func row(_ report: SupabaseData.CommunityReportRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title(report))
                    .font(AppFont.body(16, weight: .semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                Spacer()
                Text(report.createdAt, style: .relative)
                    .font(AppFont.body(13))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            if report.targetType == "comment" {
                Text(commentTexts[report.targetId].map { "“\($0)”" } ?? "Comment already removed")
                    .font(AppFont.body(15))
                    .foregroundStyle(AppTheme.textSecondary)
            } else {
                Text("\(report.targetType.capitalized) \(report.targetId)")
                    .font(AppFont.body(13))
                    .foregroundStyle(AppTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let note = report.note, !note.isEmpty {
                Text(note).font(AppFont.body(14)).foregroundStyle(AppTheme.textSecondary)
            }
            HStack(spacing: AppSpacing.sm) {
                if report.targetType == "comment", commentTexts[report.targetId] != nil {
                    Button("Delete comment", role: .destructive) { deleteComment(report) }
                        .buttonStyle(.bordered)
                }
                if report.targetType == "user" {
                    Button("Disable account", role: .destructive) { disable(report) }
                        .buttonStyle(.bordered)
                }
                Button("Handled") { close(report) }
                    .buttonStyle(.bordered)
            }
            .font(AppFont.body(14, weight: .semibold))
        }
        .padding(.vertical, 4)
    }

    private func title(_ report: SupabaseData.CommunityReportRow) -> String {
        let reason = CommunityReportReason.allCases.first { $0.code == report.reason }?.title
            ?? (report.reason == "blocked" ? "Blocked by someone" : report.reason)
        return "\(report.targetType.capitalized): \(reason)"
    }

    private func load() async {
        guard let rows = await environment.openCommunityReports() else { failed = true; return }
        failed = false
        reports = rows
        for report in rows where report.targetType == "comment" && commentTexts[report.targetId] == nil {
            if let text = await environment.reportedCommentText(id: report.targetId) {
                commentTexts[report.targetId] = text
            }
        }
    }

    private func close(_ report: SupabaseData.CommunityReportRow) {
        Task {
            if await environment.closeCommunityReport(id: report.id) {
                withAnimation { reports?.removeAll { $0.id == report.id } }
            }
        }
    }

    private func deleteComment(_ report: SupabaseData.CommunityReportRow) {
        Task {
            if await environment.adminDeleteComment(id: report.targetId) {
                commentTexts[report.targetId] = nil
                close(report)
            }
        }
    }

    private func disable(_ report: SupabaseData.CommunityReportRow) {
        Task {
            if await environment.setUserDisabled(userId: report.targetId, disabled: true) { close(report) }
        }
    }
}
