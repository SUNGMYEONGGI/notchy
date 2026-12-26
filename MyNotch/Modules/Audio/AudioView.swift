import SwiftUI

struct AudioView: View {
    let audio: AudioController

    var body: some View {
        if let state = audio.state {
            if state.devices.isEmpty {
                ModuleMessage(
                    symbol: "speaker.slash.fill", title: L10n.tr("소리를 낼 장치가 없습니다"),
                    detail: L10n.tr("스피커나 헤드폰을 연결하면 여기에 나타납니다"))
            } else {
                HStack(spacing: 10) {
                    volume(state).frame(maxWidth: .infinity)
                    devices(state).frame(maxWidth: .infinity)
                }
            }
        } else {
            ModuleMessage(symbol: "speaker.wave.2.fill", title: L10n.tr("소리 장치 확인 중"))
        }
    }

    // MARK: 볼륨

    private func volume(_ state: AudioState) -> some View {
        let isMuted = state.isMuted == true
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(verbatim: state.devices.first { $0.id == state.current }?.name ?? L10n.tr("선택된 출력 장치 없음"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .truncationMode(.middle)
                Spacer(minLength: 12)
                status(state).font(.notchLabel).layoutPriority(1)
            }
            .lineLimit(1)
            .frame(height: 20)
            Spacer(minLength: 8)
            if let volume = audio.volume {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(verbatim: "\(Int((volume * 100).rounded()))").font(.hero(60))
                    Text(verbatim: "%").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.secondary)
                }
                .foregroundStyle(isMuted ? Theme.tertiary : .white)
                .accessibilityHidden(true)
            } else {
                Text(L10n.tr("이 장치의 볼륨은 여기서 조절할 수 없습니다")).font(.notchTitle)
                Text(state.current == nil ? L10n.tr("오른쪽에서 출력 장치를 골라 주세요") : L10n.tr("장치에 있는 버튼으로 조절해 주세요"))
                    .font(.notchBody)
                    .foregroundStyle(Theme.secondary)
                    .padding(.top, 4)
            }
            Spacer(minLength: 8)
            if let error = audio.error {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                    .font(.notchLabel)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .padding(.bottom, 6)
            }
            HStack(spacing: 12) {
                muteButton(state)
                if let volume = audio.volume { VolumeSlider(audio: audio, volume: volume, isMuted: isMuted) }
            }
        }
        .padding(14)
        .frame(maxHeight: .infinity)
        .card()
    }

    @ViewBuilder
    private func status(_ state: AudioState) -> some View {
        if state.isMuted == true {
            Text(L10n.tr("음소거됨")).foregroundStyle(.tint)
        } else if state.isMuted == nil {
            Text(L10n.tr("음소거 미지원")).foregroundStyle(Theme.secondary)
        }
    }

    private func muteButton(_ state: AudioState) -> some View {
        let isMuted = state.isMuted == true
        let label = state.isMuted == nil ? L10n.tr("음소거를 지원하지 않는 장치") : isMuted ? L10n.tr("음소거 해제") : L10n.tr("음소거")
        return Button { audio.setMuted(!isMuted) } label: {
            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        }
        .buttonStyle(IconButtonStyle(size: 32, prominent: isMuted))
        .disabled(state.isMuted == nil)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: 출력 장치

    private func devices(_ state: AudioState) -> some View {
        TitledCard(L10n.tr("출력 장치"), symbol: "hifispeaker.fill") {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(state.devices) { AudioDeviceRow(audio: audio, device: $0, isCurrent: $0.id == state.current) }
                }
            }
            .scrollIndicators(.automatic)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.tr("출력 장치"))
        }
    }
}

private struct AudioDeviceRow: View {
    let audio: AudioController
    let device: AudioDevice
    let isCurrent: Bool
    @State private var isHovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                Image(systemName: device.symbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                    Text(verbatim: device.connection).font(.notchLabel).foregroundStyle(Theme.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.tint) }
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(isCurrent ? Theme.selected : isHovering ? Theme.surface : .clear, in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name), \(device.connection)")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
    }

    private func select() {
        if !isCurrent { audio.select(device) }
    }
}

/// 가는 볼륨 막대. 포인터를 올리면 굵어진다. 끌기, 방향키, VoiceOver로 조절한다.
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
                    if !isDragging {
                        isDragging = true
                        audio.setDragging(true)
                    }
                    audio.setVolume(Float(($0.location.x - Self.thumb / 2) / (width - Self.thumb)))
                }
                .onEnded { _ in endDragging() })
        }
        .frame(height: 32)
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

    private func endDragging() {
        guard isDragging else { return }
        isDragging = false
        audio.setDragging(false)
    }
}
