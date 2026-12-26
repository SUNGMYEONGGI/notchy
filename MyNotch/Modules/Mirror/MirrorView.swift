import SwiftUI

struct MirrorView: View {
    let module: MirrorModule

    private var camera: MirrorCamera { module.camera }

    var body: some View {
        HStack(spacing: 10) {
            mirror
            VStack(spacing: 10) {
                if let cameras = camera.cameras, cameras.count > 1 { picker(cameras) }
            }
            .frame(width: 212)
        }
        // 탭을 바꾸거나 노치를 닫으면 화면이 사라지면서 카메라도 꺼진다.
        .onAppear { camera.open() }
        .onDisappear { camera.close() }
    }

    // MARK: 미러

    private var mirror: some View {
        ZStack {
            switch camera.phase {
            case .off:
                ModuleMessage(
                    symbol: "web.camera", title: L10n.tr("카메라가 꺼져 있습니다", en: "Camera is off"),
                    detail: L10n.tr("탭을 닫으면 저절로 꺼집니다", en: "Turns off when you leave this tab")
                ) { turnOnButton }
            case .problem(let problem): message(problem)
            case .starting, .on:
                if let layer = camera.layer { CameraPreview(content: layer) { camera.turnOff() } }
                if camera.phase == .starting {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(L10n.tr("카메라 켜는 중", en: "Turning on camera"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if camera.isShowing {
                Button { camera.turnOff() } label: { Image(systemName: "video.slash.fill") }
                    .buttonStyle(IconButtonStyle(size: 28))
                    .background(.black.opacity(0.45), in: .circle)
                    .help(L10n.tr("카메라 끄기", en: "Turn Off Camera"))
                    .accessibilityLabel(L10n.tr("카메라 끄기", en: "Turn Off Camera"))
                    .padding(8)
            }
        }
        .clipShape(.rect(cornerRadius: Theme.cardRadius, style: .continuous))
        .card()
    }

    private var turnOnButton: some View {
        Button(L10n.tr("카메라 켜기", en: "Turn On Camera")) { camera.turnOn() }
    }

    @ViewBuilder
    private func message(_ problem: CameraProblem) -> some View {
        let symbol = "video.slash.fill"
        switch problem {
        case .denied:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("카메라 권한이 꺼져 있습니다", en: "Camera access is off"),
                detail: L10n.tr("개인정보 보호 설정에서 MyNotch를 켜 주세요", en: "Turn on MyNotch in Privacy settings")
            ) { Button(L10n.tr("시스템 설정 열기", en: "Open System Settings")) { module.openPrivacySettings() } }
        case .restricted:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("카메라 사용이 제한되어 있습니다", en: "Camera use is restricted"),
                detail: L10n.tr("관리 정책이나 스크린 타임이 막고 있습니다", en: "Blocked by a policy or Screen Time"))
        case .noCamera:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("카메라가 없습니다", en: "No camera found"),
                detail: L10n.tr("카메라를 연결하면 여기서 켤 수 있습니다", en: "Connect one to use it here"))
        case .busy:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("다른 앱이 카메라를 쓰고 있습니다", en: "Camera is in use"),
                detail: L10n.tr("그 앱을 끝낸 뒤 다시 켜 주세요", en: "Quit the other app, then try again")
            ) { turnOnButton }
        case .disconnected:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("카메라 연결이 끊겼습니다", en: "Camera disconnected"),
                detail: camera.cameras?.isEmpty == false ? L10n.tr("다른 카메라로 다시 켤 수 있습니다", en: "You can turn on another camera") : nil
            ) { if camera.cameras?.isEmpty == false { turnOnButton } }
        case .failed:
            ModuleMessage(
                symbol: symbol, title: L10n.tr("카메라를 켜지 못했습니다", en: "Couldn't start the camera"),
                detail: L10n.tr("덮개가 열려 있는지 확인하고 다시 켜 주세요", en: "Check that the lid is open and try again")
            ) { turnOnButton }
        }
    }

    // MARK: 카메라 선택

    private func picker(_ cameras: [Camera]) -> some View {
        let name = camera.current?.name ?? L10n.tr("자동 선택", en: "Automatic")
        return Menu {
            ForEach(cameras) { item in
                Toggle(item.name, isOn: Binding { camera.current == item } set: { _ in camera.select(item) })
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "web.camera").foregroundStyle(Theme.secondary)
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.secondary)
            }
            .font(.notchBody)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .card(radius: 12)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(L10n.tr("카메라 선택", en: "Choose Camera"))
        .accessibilityValue(name)
    }
}

/// 카메라 레이어를 붙인다. 창이 숨겨지거나 화면이 잠기면 SwiftUI가 화면을 그대로 둘 수 있어 창의 상태를 직접 본다.
struct CameraPreview: NSViewRepresentable {
    let content: CALayer
    let onHidden: () -> Void

    func makeNSView(context: Context) -> PreviewView { PreviewView(content: content, onHidden: onHidden) }
    func updateNSView(_ view: PreviewView, context: Context) {}

    final class PreviewView: NSView {
        private let content: CALayer
        private let onHidden: () -> Void

        init(content: CALayer, onHidden: @escaping () -> Void) {
            self.content = content
            self.onHidden = onHidden
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(content)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = bounds
            CATransaction.commit()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            guard let newWindow else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
        }

        @objc private func visibilityChanged() {
            if window?.occlusionState.contains(.visible) != true { onHidden() }
        }
    }
}

struct MirrorSettings: View {
    let module: MirrorModule

    var body: some View {
        @Bindable var camera = module.camera
        Form {
            Section {
                Toggle(L10n.tr("탭을 열면 카메라 바로 켜기", en: "Turn on camera when the tab opens"), isOn: $camera.startsOnOpen)
            } header: {
                Text(L10n.tr("카메라", en: "Camera"))
            } footer: {
                Text(L10n.tr(
                    "끄면 미러 탭의 버튼을 눌러야 켜집니다. 노치를 닫거나 다른 탭으로 가면 항상 꺼집니다.",
                    en: "When off, the camera starts only from the button in the Mirror tab. It always stops when you close the notch or switch tabs."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
