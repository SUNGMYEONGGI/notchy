import SwiftUI

/// 출력 장치를 한 줄씩 보여 주고, 사용 중인 장치만 펼쳐 그 안에서 볼륨을 조절한다.
struct AudioView: View {
    let audio: AudioController
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        if let state = audio.state {
            if state.devices.isEmpty {
                ModuleMessage(
                    symbol: "speaker.slash.fill", title: L10n.tr("소리를 낼 장치가 없습니다"),
                    detail: L10n.tr("스피커나 헤드폰을 연결하면 여기에 나타납니다"))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 6) {
                            if state.current == nil {
                                Text(L10n.tr("출력 장치를 골라 주세요")).font(.notchBody).foregroundStyle(Theme.secondary)
                            }
                            ForEach(state.devices) { AudioDeviceRow(audio: audio, state: state, device: $0) }
                        }
                        .animation(reducesMotion ? nil : .spring(duration: 0.3), value: state.current)
                    }
                    .scrollIndicators(.automatic)
                    // 목록이 길어도 열자마자 볼륨을 조절할 수 있게 한다.
                    .onAppear { proxy.scrollTo(state.current) }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L10n.tr("출력 장치"))
            }
        } else {
            ModuleMessage(symbol: "speaker.wave.2.fill", title: L10n.tr("소리 장치 확인 중"))
        }
    }
}

private struct AudioDeviceRow: View {
    let audio: AudioController
    let state: AudioState
    let device: AudioDevice
    @State private var isHovering = false

    private var isCurrent: Bool { device.id == state.current }
    private var isMuted: Bool { state.isMuted == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: select) { summary }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(device.name), \(device.connection)")
                .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, select)
            if isCurrent { controls.padding(.horizontal, 14).padding(.bottom, 12).transition(.opacity) }
        }
        .card(isCurrent ? Theme.raised : isHovering ? Theme.surface : Theme.surface.opacity(0.5))
        .onHover { isHovering = $0 }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            Image(systemName: device.symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                Text(verbatim: device.connection).font(.notchLabel).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 12)
            if isCurrent, let volume = audio.volume {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(verbatim: "\(Int((volume * 100).rounded()))").font(.hero(26))
                    Text(verbatim: "%").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
                .foregroundStyle(isMuted ? Theme.tertiary : .white)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: isCurrent ? 56 : 48)
        .contentShape(.rect)
    }

    @ViewBuilder
    private var controls: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let volume = audio.volume {
                HStack(spacing: 12) {
                    muteButton
                    VolumeSlider(audio: audio, volume: volume, isMuted: isMuted)
                }
            } else {
                HStack(spacing: 12) {
                    if state.isMuted != nil { muteButton }
                    Text(L10n.tr("이 장치의 볼륨은 여기서 조절할 수 없습니다. 장치에 있는 버튼으로 조절해 주세요"))
                        .font(.notchBody)
                        .foregroundStyle(Theme.secondary)
                }
            }
            if let error = audio.error {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.notchLabel)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var muteButton: some View {
        let label = state.isMuted == nil ? L10n.tr("음소거를 지원하지 않는 장치") : isMuted ? L10n.tr("음소거 해제") : L10n.tr("음소거")
        return Button { audio.setMuted(!isMuted) } label: {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
        .buttonStyle(IconButtonStyle(size: 32, prominent: isMuted))
        .disabled(state.isMuted == nil)
        .help(label)
        .accessibilityLabel(label)
    }

    private func select() {
        if !isCurrent { audio.select(device) }
    }
}

/// 가는 볼륨 막대. 포인터를 올리면 굵어진다. 끌기, 스크롤, 방향키, VoiceOver로 조절한다.
private struct VolumeSlider: View {
    let audio: AudioController
    let volume: Float
    let isMuted: Bool
    @State private var isDragging = false
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// 창이 닫히는 등 끌기가 취소되면 `onEnded` 없이 `false`로 돌아온다.
    @GestureState private var isPressed = false

    private static let thumb: CGFloat = 14

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1), height: CGFloat = isHovering || isPressed ? 8 : 5
            // 손잡이가 막대 밖으로 나가지 않으면서 색칠한 끝과 늘 만나게 한다.
            let center = Self.thumb / 2 + (width - Self.thumb) * CGFloat(volume)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.raised).frame(height: height)
                Capsule().fill(isMuted ? AnyShapeStyle(Theme.tertiary) : AnyShapeStyle(.tint)).frame(width: center, height: height)
                Circle().fill(isMuted ? Color(white: 0.7) : .white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .offset(x: center - Self.thumb / 2)
            }
            .animation(reducesMotion ? nil : .spring(duration: 0.2), value: height)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .onHover { isHovering = $0 }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isPressed) { _, isPressed, _ in isPressed = true }
                .onChanged {
                    beginDragging()
                    audio.setVolume(Float(($0.location.x - Self.thumb / 2) / (width - Self.thumb)))
                }
                .onEnded { _ in endDragging() })
        }
        .frame(height: 32)
        .scrollAdjusts { audio.volume.map(Double.init) } set: { audio.setVolume(Float($0)) } onEditing: {
            if $0 { beginDragging() } else if !isPressed { endDragging() }
        }
        .onChange(of: isPressed) { if !isPressed { endDragging() } }
        .onDisappear { endDragging() }
        .contentShape(.focusEffect, .capsule)
        .focusable()
        .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow], phases: [.down, .repeat]) {
            audio.adjustVolume(by: $0.key == .leftArrow || $0.key == .downArrow ? -0.05 : 0.05)
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(L10n.tr("볼륨"))
        .accessibilityValue(isMuted ? L10n.tr("%lld%%, 음소거됨", Int((volume * 100).rounded())) : "\(Int((volume * 100).rounded()))%")
        .accessibilityAdjustableAction {
            switch $0 {
            case .increment: audio.adjustVolume(by: 0.05)
            case .decrement: audio.adjustVolume(by: -0.05)
            @unknown default: break
            }
        }
    }

    private func beginDragging() {
        guard !isDragging else { return }
        isDragging = true
        audio.setDragging(true)
    }

    private func endDragging() {
        guard isDragging else { return }
        isDragging = false
        audio.setDragging(false)
    }
}
