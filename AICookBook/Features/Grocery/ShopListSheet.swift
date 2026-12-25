//
//  ShopListSheet.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  Pick a store, tap each item: its search opens in that store's app, you add it there. A tick
//  shows what you've already opened, so you can come back and carry on (ShopStores.swift).
//

import SwiftUI
import UIKit

struct ShopListSheet: View {
    let items: [GroceryItem]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(ShopStore.storageKey) private var storeRaw = ShopStore.instamart.rawValue
    @State private var opened: Set<String> = []
    @State private var copied = false

    private var store: ShopStore { ShopStore(rawValue: storeRaw) ?? .instamart }
    private var lines: [ShopList.Line] { ShopList.lines(items) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    storePicker
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } footer: {
                    Text("Tap an item to search for it in \(store.title). Add it to your cart there.")
                }
                Section {
                    ForEach(lines) { line in lineRow(line) }
                } header: {
                    Text("\(lines.count) to buy · \(opened.count) opened")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppScreenBackground())
            .navigationTitle("Shop this list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = ShopList.text(lines)
                        Haptics.success()
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy list", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
            .onChange(of: storeRaw) { _, _ in opened = [] }
        }
    }

    private var storePicker: some View {
        Picker("Store", selection: $storeRaw) {
            ForEach(ShopStore.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
    }

    private func lineRow(_ line: ShopList.Line) -> some View {
        let done = opened.contains(line.id)
        return Button {
            guard let url = store.searchURL(for: line.term) else { return }
            Haptics.tap()
            opened.insert(line.id)
            openURL(url)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: done ? "checkmark.circle.fill" : "magnifyingglass.circle")
                    .font(.system(size: 22))
                    .foregroundStyle(done ? AppTheme.accent : AppTheme.textTertiary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.term.prefix(1).uppercased() + line.term.dropFirst())
                        .font(AppFont.body(16, weight: .semibold))
                        .foregroundStyle(done ? AppTheme.textSecondary : AppTheme.textPrimary)
                    if !line.amount.isEmpty {
                        Text(line.amount)
                            .font(AppFont.body(13))
                            .foregroundStyle(AppTheme.textSecondary)
                    }
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppTheme.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(line.term)\(line.amount.isEmpty ? "" : ", \(line.amount)"). Search in \(store.title)")
    }
}
