import SwiftUI

/// 위쪽 막대에서 볼 앱을 고르는 메뉴.
struct AppSheetPicker: View {
    let module: WorkspaceModule

    var body: some View {
        Spacer(minLength: 0)
        Menu {
            ForEach(module.sheets) { sheet in
                Button { module.pickedApp = sheet.id } label: {
                    if sheet.id == module.currentSheet?.id { Label(sheet.name, systemImage: "checkmark") } else { Text(verbatim: sheet.name) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: module.currentSheet?.name ?? L10n.tr("앱 고르기", en: "Choose App"))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillButtonStyle())
        .frame(maxWidth: 220, alignment: .trailing)
        .accessibilityLabel(L10n.tr("목록을 볼 앱", en: "App to show"))
        .accessibilityValue(module.currentSheet?.name ?? L10n.tr("없음"))
    }
}

struct AppSheetView: View {
    let module: WorkspaceModule

    var body: some View {
        if let sheet = module.currentSheet {
            let shortcuts = sheet.visibleShortcuts
            if shortcuts.isEmpty, sheet.bookmarks.isEmpty {
                message(L10n.tr("‘%@’ 목록이 비어 있습니다", en: "The list for “%@” is empty", sheet.name))
            } else {
                HStack(spacing: 8) {
                    if !shortcuts.isEmpty { shortcutCard(shortcuts) }
                    if !sheet.bookmarks.isEmpty {
                        bookmarkCard(sheet.bookmarks).frame(maxWidth: shortcuts.isEmpty ? .infinity : 210)
                    }
                }
            }
        } else {
            message(module.activeApp.map { L10n.tr("‘%@’의 목록이 없습니다", en: "No list for “%@”", $0.name) } ?? L10n.tr("볼 앱을 골라 주세요", en: "Choose an app to show"))
        }
    }

    private func message(_ title: String) -> some View {
        ModuleMessage(
            symbol: "keyboard", title: title,
            detail: L10n.tr("설정 > 작업 공간에서 단축키와 북마크를 추가하세요", en: "Add shortcuts and bookmarks in Settings > Workspace"))
            .card()
    }

    private func shortcutCard(_ shortcuts: [AppSheet.Shortcut]) -> some View {
        TitledCard(L10n.tr("단축키"), symbol: "keyboard") {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 6) {
                    ForEach(shortcuts) { shortcut in
                        HStack(spacing: 8) {
                            Text(verbatim: shortcut.title)
                                .font(.notchBody)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(shortcut.title)
                            Text(verbatim: shortcut.keys)
                                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                .padding(.horizontal, 7)
                                .frame(minWidth: 26, minHeight: 21)
                                .background(Theme.raised, in: .rect(cornerRadius: 6, style: .continuous))
                                .layoutPriority(1)
                        }
                        .lineLimit(1)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func bookmarkCard(_ bookmarks: [OpenTarget]) -> some View {
        TitledCard(L10n.tr("북마크", en: "Bookmarks"), symbol: "bookmark") {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(bookmarks) { bookmark in
                        Button { module.launch(LauncherEntry(bookmark)) } label: {
                            HStack(spacing: 7) {
                                Image(systemName: targetSymbol(bookmark))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.tint)
                                    .frame(width: 16)
                                    .accessibilityHidden(true)
                                Text(verbatim: bookmark.name)
                                    .font(.notchBody)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                            }
                            .frame(height: 25)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(bookmark.value)
                        .accessibilityLabel(L10n.tr("%@ 열기", bookmark.name))
                    }
                }
            }
        }
    }
}
