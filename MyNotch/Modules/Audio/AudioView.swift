import SwiftUI

struct AudioView: View {
    let audio: AudioController

    var body: some View {
        if let state = audio.state {
            if state.devices.isEmpty {
                ModuleMessage(title: "소리를 낼 장치가 없습니다")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    volume(state)
                    if let error = audio.error {
                        Text(verbatim: error).font(.caption).foregroundStyle(.orange).lineLimit(1)
                    }
                    Divider()
                    Text("출력 장치").font(.caption).foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(state.devices) { row($0, isCurrent: $0.id == state.current) }
                        }
                    }
                }
            }
        } else {
            ModuleMessage(title: "소리 장치 확인 중")
        }
    }

    private func volume(_ state: AudioState) -> some View {
        HStack(spacing: 10) {
            if let isMuted = state.isMuted {
                Button { audio.setMuted(!isMuted) } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 28, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isMuted ? "음소거 해제" : "음소거")
            }
            if let volume = audio.volume {
                Slider(
                    value: Binding(get: { audio.volume ?? volume }, set: audio.setVolume),
                    in: 0...1, onEditingChanged: audio.setDragging)
                    .accessibilityLabel("볼륨")
                Text(volume, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            } else {
                Text("이 장치의 볼륨은 여기서 조절할 수 없습니다").foregroundStyle(.secondary)
                Spacer()
            }
            if state.isMuted == nil {
                Text("음소거 미지원").font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .controlSize(.small)
        .lineLimit(1)
        .frame(height: 24)
    }

    private func row(_ device: AudioDevice, isCurrent: Bool) -> some View {
        Button { if !isCurrent { audio.select(device) } } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").opacity(isCurrent ? 1 : 0).accessibilityHidden(true)
                Text(verbatim: device.name).lineLimit(1).truncationMode(.tail)
                Spacer()
            }
            .font(.subheadline)
            .frame(height: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
