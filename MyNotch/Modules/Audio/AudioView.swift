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
                VStack(spacing: 10) {
                    // 장치가 적으면 남는 높이를 볼륨에 쓴다.
                    volume(state).frame(maxHeight: state.devices.count <= 3 ? .infinity : nil)
                    devices(state)
                }
            }
        } else {
            ModuleMessage(symbol: "speaker.wave.2.fill", title: L10n.tr("소리 장치 확인 중"))
        }
    }

    // MARK: 볼륨

    private func volume(_ state: AudioState) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(verbatim: state.devices.first { $0.id == state.current }?.name ?? L10n.tr("선택된 출력 장치 없음"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .truncationMode(.middle)
                Spacer(minLength: 12)
                status(state).font(.notchLabel).layoutPriority(1)
            }
            .lineLimit(1)
            .frame(height: 18)
            HStack(spacing: 14) {
                muteButton(state)
                if let volume = audio.volume {
                    VolumeSlider(audio: audio, volume: volume, isMuted: state.isMuted == true)
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(verbatim: "\(Int((volume * 100).rounded()))").font(.hero(32))
                        Text(verbatim: "%").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.secondary)
                    }
                    .foregroundStyle(state.isMuted == true ? Theme.secondary : .white)
                    .frame(width: 80, alignment: .trailing)
                    .accessibilityHidden(true)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.tr("이 장치의 볼륨은 여기서 조절할 수 없습니다")).font(.notchTitle)
                        Text(state.current == nil ? L10n.tr("아래에서 출력 장치를 골라 주세요") : L10n.tr("장치에 있는 버튼으로 조절해 주세요"))
                            .font(.notchBody)
                            .foregroundStyle(Theme.secondary)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(minHeight: 46, maxHeight: 64)
            .frame(maxHeight: state.devices.count <= 3 ? .infinity : nil)
        }
        .padding(14)
        .card()
    }

    @ViewBuilder
    private func status(_ state: AudioState) -> some View {
        if let error = audio.error {
            Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .foregroundStyle(.orange)
        } else if state.isMuted == true {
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
        .buttonStyle(IconButtonStyle(size: 46, prominent: isMuted))
        .disabled(state.isMuted == nil)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: 출력 장치

    @ViewBuilder
    private func devices(_ state: AudioState) -> some View {
        Group {
            if state.devices.count <= 3 {
                HStack(spacing: 10) {
                    ForEach(state.devices) { device($0, isCurrent: $0.id == state.current, isTall: state.devices.count > 1) }
                }
                .frame(maxHeight: 108)
                .fixedSize(horizontal: false, vertical: state.devices.count == 1)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                        ForEach(state.devices) { device($0, isCurrent: $0.id == state.current, isTall: false) }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("출력 장치"))
    }

    private func device(_ device: AudioDevice, isCurrent: Bool, isTall: Bool) -> some View {
        let layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 10))
        return Button { if !isCurrent { audio.select(device) } } label: {
            layout {
                HStack {
                    Image(systemName: device.symbol)
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.white))
                        .frame(width: 34, height: 34)
                        .background(isCurrent ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Theme.raised), in: .circle)
                    if isTall {
                        Spacer()
                        if isCurrent { checkmark }
                    }
                }
                if isTall { Spacer(minLength: 4) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: device.name).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                    Text(verbatim: isCurrent ? L10n.tr("사용 중 · %@", device.connection) : device.connection).font(.notchLabel).foregroundStyle(Theme.secondary)
                }
                .lineLimit(1)
                if !isTall {
                    Spacer(minLength: 0)
                    if isCurrent { checkmark }
                }
            }
            .padding(isTall ? 12 : 10)
            .frame(maxWidth: .infinity, maxHeight: isTall ? .infinity : nil, alignment: .leading)
            .card(isCurrent ? Theme.raised : Theme.surface)
            .contentShape(.rect(cornerRadius: Theme.cardRadius))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name), \(device.connection)")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if !isCurrent { audio.select(device) } }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.tint)
    }
}

/// 두꺼운 알약 모양 볼륨 막대. 끌기, 방향키, VoiceOver로 조절한다.
private struct VolumeSlider: View {
    let audio: AudioController
    let volume: Float
    let isMuted: Bool
    @State private var isDragging = false
    /// 창이 닫히는 등 끌기가 취소되면 `onEnded` 없이 `false`로 돌아온다.
    @GestureState private var isPressed = false

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(Theme.raised).overlay(alignment: .leading) {
                Rectangle()
                    .fill(isMuted ? AnyShapeStyle(Theme.selected) : AnyShapeStyle(.tint))
                    .frame(width: geometry.size.width * CGFloat(volume))
            }
            .clipShape(.capsule)
            .contentShape(.capsule)
            .gesture(DragGesture(minimumDistance: 0)
                .updating($isPressed) { _, isPressed, _ in isPressed = true }
                .onChanged {
                    if !isDragging {
                        isDragging = true
                        audio.setDragging(true)
                    }
                    audio.setVolume(Float($0.location.x / geometry.size.width))
                }
                .onEnded { _ in endDragging() })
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

    private func endDragging() {
        guard isDragging else { return }
        isDragging = false
        audio.setDragging(false)
    }
}
