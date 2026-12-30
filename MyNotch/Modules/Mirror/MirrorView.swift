import SwiftUI

struct MirrorView: View {
    let module: MirrorModule

    private var camera: MirrorCamera { module.camera }

    var body: some View {
        HStack(spacing: 10) {
            mirror
            VStack(spacing: 10) {
                MicCard(mic: module.mic)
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

private struct MicCard: View {
    let mic: MicController

    var body: some View {
        TitledCard(title: L10n.tr("마이크", en: "Microphone"), symbol: "mic") {
            if mic.device?.isRunning == true {
                Text(L10n.tr("사용 중", en: "In use")).font(.notchLabel).foregroundStyle(.tint)
            }
        } content: {
            VStack(spacing: 8) {
                button
                VStack(spacing: 2) {
                    Text(verbatim: title).font(.notchTitle)
                    Text(verbatim: detail).font(.notchLabel).foregroundStyle(Theme.secondary).truncationMode(.middle)
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var title: String {
        guard let device = mic.device else {
            return mic.isLoaded ? L10n.tr("마이크가 없습니다", en: "No microphone") : L10n.tr("마이크 확인 중", en: "Checking microphone")
        }
        return device.isMuted ? L10n.tr("꺼짐", en: "Off") : L10n.tr("켜짐", en: "On")
    }

    private var detail: String {
        guard let device = mic.device else { return mic.isLoaded ? L10n.tr("연결하면 여기에 나타납니다", en: "Connect one to see it here") : " " }
        // 볼륨 0은 장치에 따라 완전한 무음이 아닐 수 있어 방법을 밝힌다.
        return switch device.control {
        case nil: L10n.tr("끌 수 없는 장치 · %@", en: "Can't be muted · %@", device.name)
        case .volume? where device.isMuted: L10n.tr("입력 볼륨 0 · %@", en: "Input volume 0 · %@", device.name)
        default: device.name
        }
    }

    private var button: some View {
        let isMuted = mic.device?.isMuted == true
        let label = isMuted ? L10n.tr("마이크 켜기", en: "Unmute Microphone") : L10n.tr("마이크 끄기", en: "Mute Microphone")
        return Button { mic.toggle() } label: { Image(systemName: isMuted ? "mic.slash.fill" : "mic.fill") }
            .buttonStyle(IconButtonStyle(size: 58, prominent: isMuted))
            .disabled(mic.device?.control == nil)
            .help(label)
            .accessibilityLabel(label)
    }
}

/// 카메라 레이어를 붙인다. 열린 창 때문에 노치가 닫히지 못해도 화면이 꺼지면 카메라를 끈다. 창이 숨겨지거나 화면이 잠기면 SwiftUI가 화면을 그대로 둘 수 있어 창의 상태를 직접 본다.
struct CameraPreview: NSViewRepresentable {
    let content: CALayer
    let onHidden: () -> Void

    func makeNSView(context: Context) -> PreviewView { PreviewView(content: content, onHidden: onHidden) }
    func updateNSView(_ view: PreviewView, context: Context) {}

    final class PreviewView: NSView {
        private let content: CALayer
        private let onHidden: () -> Void
        private let workspace: NotificationCenter

        init(content: CALayer, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter, onHidden: @escaping () -> Void) {
            self.content = content
            self.workspace = workspace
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
            workspace.removeObserver(self)
            guard let newWindow else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: newWindow)
            workspace.addObserver(self, selector: #selector(displaySlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        }

        @objc private func displaySlept() { onHidden() }

        @objc private func visibilityChanged() {
            if window?.occlusionState.contains(.visible) != true { onHidden() }
        }
    }
}

struct MirrorSettings: View {
    let module: MirrorModule

    var body: some View {
        @Bindable var module = module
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
            Section {
                Toggle(L10n.tr("접힌 노치에 마이크 상태 표시", en: "Show microphone status in the closed notch"), isOn: $module.showsMic)
            } header: {
                Text(L10n.tr("마이크", en: "Microphone"))
            } footer: {
                Text(L10n.tr(
                    "이 앱으로 마이크를 끄면 계속 보이고, 켜져 있을 때는 어떤 앱이 마이크를 쓰는 동안에만 보입니다. 모듈을 끄거나 앱을 종료하면 원래대로 되돌립니다. 끄고 켜는 단축키는 단축키 화면에서 정합니다.",
                    en: "Always shown while muted from MyNotch; otherwise shown only while an app uses the microphone. Quitting the app or turning off this module restores the microphone. Set a toggle shortcut in Shortcuts."))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
