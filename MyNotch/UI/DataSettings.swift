import SwiftUI

struct DataSettings: View {
    private let backup = Backup()
    @State private var message: String?
    @State private var isStaged = false
    @State private var candidate: URL?

    var body: some View {
        Form {
            Section {
                LabeledContent(L10n.tr("데이터 폴더")) {
                    Button(L10n.tr("Finder에서 보기")) { NSWorkspace.shared.activateFileViewerSelecting([.myNotchData]) }
                }
                LabeledContent(L10n.tr("백업")) { Button(L10n.tr("내보내기…"), action: export) }
                LabeledContent(L10n.tr("복원")) {
                    if isStaged {
                        HStack {
                            Button(L10n.tr("취소")) { attempt { try backup.cancelStaged() } }
                            Button(L10n.tr("종료하고 적용")) { NSApp.terminate(nil) }
                        }
                    } else {
                        Button(L10n.tr("백업 선택…"), action: choose)
                    }
                }
                if let message { Text(verbatim: message).foregroundStyle(.secondary) }
            } footer: {
                Text(L10n.tr("백업에는 클립보드 기록과 메모도 암호화하지 않은 채 들어갑니다. 복원하면 지금 데이터는 지우지 않고 같은 위치에 \"복원 전\" 이름으로 남깁니다."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { isStaged = backup.isStaged }
        .confirmationDialog(
            L10n.tr("이 백업으로 되돌릴까요?"), isPresented: Binding { candidate != nil } set: { if !$0 { candidate = nil } }, presenting: candidate
        ) { url in
            Button(L10n.tr("복원 준비")) {
                if attempt({ try backup.stage(url) }) { message = L10n.tr("MyNotch를 종료하고 다시 열면 복원됩니다") }
            }
        } message: { Text(L10n.tr("%@\n지금 데이터와 설정이 백업 시점으로 바뀝니다.", $0.lastPathComponent)) }
    }

    private func export() {
        pick(L10n.tr("여기에 백업")) { folder in
            attempt {
                let settings = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
                message = L10n.tr("\"%@\"에 저장했습니다", try backup.export(to: folder, settings: settings).lastPathComponent)
            }
        }
    }

    private func choose() { pick(L10n.tr("선택")) { candidate = $0 } }

    @discardableResult
    private func attempt(_ action: () throws -> Void) -> Bool {
        defer { isStaged = backup.isStaged }
        do {
            message = nil
            try action()
            return true
        } catch {
            message = L10n.tr("실패했습니다: %@", error.localizedDescription)
            return false
        }
    }

    private func pick(_ prompt: String, _ action: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.begin { if $0 == .OK, let url = panel.url { action(url) } }
    }
}
