import SwiftUI

/// 정리할 폴더와 기간. 화면 맨 윗줄에 들어간다.
struct FolderTidyControls: View {
    let tidy: FolderTidy

    var body: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            Menu {
                Button(L10n.tr("다운로드", en: "Downloads")) { Task { await tidy.setFolder(nil) } }
                Button(L10n.tr("폴더 선택…")) { Task { await chooseFolder() } }
            } label: {
                Label(tidy.folderName, systemImage: "folder").frame(maxWidth: 130).fixedSize()
            }
            .help(tidy.settings.folder?.path ?? "")
            .accessibilityLabel(L10n.tr("정리할 폴더: %@", en: "Folder to tidy: %@", tidy.folderName))
            Menu {
                ForEach([0, 1, 7, 30, 90], id: \.self) { days in Button(Self.age(days)) { tidy.setMinDays(days) } }
            } label: {
                Text(verbatim: Self.age(tidy.settings.minDays))
            }
            .accessibilityLabel(L10n.tr("옮길 파일의 기간: %@", en: "File age: %@", Self.age(tidy.settings.minDays)))
            Button(L10n.tr("새로고침"), systemImage: "arrow.clockwise") { tidy.refresh() }
                .labelStyle(.iconOnly)
                .buttonStyle(IconButtonStyle())
                .help(L10n.tr("새로고침"))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PillButtonStyle())
        .disabled(tidy.isWorking)
    }

    private static func age(_ days: Int) -> String {
        days == 0 ? L10n.tr("모든 날짜", en: "Any age")
            : days == 1 ? L10n.tr("1일 지난 것", en: "1+ day old") : L10n.tr("%lld일 지난 것", en: "%lld+ days old", days)
    }

    private func chooseFolder() async {
        let panel = NSOpenPanel()
        (panel.canChooseFiles, panel.canChooseDirectories) = (false, true)
        panel.message = L10n.tr("정리할 폴더를 고르세요", en: "Choose a folder to tidy")
        // Dock에 없는 앱은 먼저 활성화해야 창이 앞에 뜬다.
        NSApp.activate()
        if await panel.begin() == .OK, let url = panel.url { await tidy.setFolder(url) }
    }
}

struct FolderTidyView: View {
    let tidy: FolderTidy

    var body: some View {
        Group {
            switch tidy.problem {
            case .denied:
                ModuleMessage(
                    symbol: "lock.fill", title: L10n.tr("‘%@’ 폴더를 볼 권한이 없습니다", en: "No access to “%@”", tidy.folderName),
                    detail: L10n.tr("시스템 설정의 파일 및 폴더에서 MyNotch를 허용해 주세요", en: "Allow MyNotch under Files & Folders in System Settings")
                ) { FolderAccessButton() }
            case .some:
                ModuleMessage(
                    symbol: "questionmark.folder.fill", title: L10n.tr("‘%@’ 폴더를 찾지 못했습니다", en: "“%@” not found", tidy.folderName),
                    detail: L10n.tr("위에서 다른 폴더를 고르거나 다시 확인해 주세요", en: "Choose another folder above or check again"))
            case nil:
                HStack(spacing: 10) {
                    categories.frame(width: 244)
                    preview
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { tidy.refresh() }
        .onDisappear { tidy.stop() }
    }

    // MARK: 분류

    private var categories: some View {
        let counts = Dictionary(grouping: tidy.plan?.files ?? [], by: \.category).mapValues(\.count)
        return LazyVGrid(columns: [GridItem(spacing: 6), GridItem(spacing: 6)], spacing: 6) {
            ForEach(TidyCategory.allCases, id: \.self) { category in
                let isOn = !tidy.settings.skipped.contains(category)
                Button { tidy.toggle(category) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.tertiary))
                        Text(verbatim: category.title).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                        Text(verbatim: "\(counts[category] ?? 0)").monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isOn ? .white : Theme.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .background(Theme.surface, in: .rect(cornerRadius: Theme.controlRadius, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("%@, %lld개", en: "%@, %lld files", category.title, counts[category] ?? 0))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .disabled(tidy.isWorking)
    }

    // MARK: 미리보기

    private var preview: some View {
        VStack(spacing: 8) {
            if tidy.files.isEmpty {
                ModuleMessage(
                    title: tidy.plan == nil ? L10n.tr("확인하는 중", en: "Checking") : L10n.tr("옮길 파일이 없습니다", en: "Nothing to move"),
                    detail: tidy.plan == nil ? nil : L10n.tr("5분 안에 바뀐 파일은 넣지 않습니다", en: "Files changed in the last 5 minutes are left out"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) { ForEach(tidy.files) { row($0) } }
                }
                .scrollIndicators(.never)
                .fadesCutEdges()
            }
            footer
        }
        .padding(12)
        .card()
    }

    private func row(_ file: TidyFile) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: file.name).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.tertiary)
            Text(verbatim: file.category.title).foregroundStyle(Theme.secondary).frame(width: 66, alignment: .leading)
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .help(file.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("%@, ‘%@’ 폴더로", en: "%@, to “%@”", file.name, file.category.title))
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(verbatim: tidy.message ?? (tidy.files.isEmpty ? "" : L10n.tr("같은 폴더 안에서 옮깁니다", en: "Moves within the same folder")))
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
                .lineLimit(2)
                .help(tidy.message ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)
            if let last = tidy.settings.last {
                Button(L10n.tr("되돌리기", en: "Undo")) { Task { await tidy.undo() } }
                    .buttonStyle(PillButtonStyle())
                    .help(L10n.tr("마지막에 옮긴 %lld개를 제자리로 돌려놓습니다", en: "Puts the last %lld files back", last.entries.count))
            }
            Button(tidy.files.isEmpty ? L10n.tr("옮기기", en: "Move") : L10n.tr("%lld개 옮기기", en: "Move %lld", tidy.files.count)) { Task { await tidy.move() } }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(tidy.files.isEmpty)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: 28)
        .disabled(tidy.isWorking)
    }
}
