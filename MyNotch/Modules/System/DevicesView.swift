import SwiftUI

/// 기기 화면의 한 줄. 아래 글자는 세 줄까지 보인다.
struct DeviceRow<Actions: View>: View {
    let symbol: String
    var isActive = false
    let title: String
    let detail: String
    var note: String?
    var problem: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.secondary))
                .frame(width: 26, height: 26)
                .background(Theme.raised, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(.notchBody.weight(.medium)).lineLimit(1).truncationMode(.middle).help(title)
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.notchLabel).monospacedDigit().foregroundStyle(Theme.secondary).lineLimit(1)
                }
                if let text = problem ?? note {
                    Text(verbatim: text)
                        .font(.notchLabel)
                        .foregroundStyle(problem == nil ? AnyShapeStyle(Theme.secondary) : AnyShapeStyle(.orange))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            actions.labelStyle(.iconOnly).buttonStyle(IconButtonStyle(size: 26))
        }
        .frame(minHeight: 34)
    }
}

/// 카드 안에서 세로로 넘기는 목록. 비어 있으면 안내만 보인다.
struct DeviceList<Content: View>: View {
    /// 있으면 목록 대신 보여 준다.
    let placeholder: String?
    @ViewBuilder var content: Content

    var body: some View {
        if let placeholder {
            Text(verbatim: placeholder)
                .font(.notchLabel)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView { VStack(alignment: .leading, spacing: 6) { content } }.scrollIndicators(.never)
        }
    }
}

struct VolumesView: View {
    let devices: DevicesModel

    var body: some View {
        TitledCard(L10n.tr("외장 볼륨", en: "External volumes"), symbol: "externaldrive.fill") {
            DeviceList(placeholder: placeholder) {
                ForEach(devices.volumes ?? []) { volume in
                    let isEjecting = devices.ejecting.contains(volume.disk)
                    let siblings = siblings(volume)
                    let kind = volume.total == nil ? nil : volume.kind.title
                    let notes = [kind, siblings].compactMap(\.self)
                    DeviceRow(
                        symbol: volume.kind.symbol, title: volume.name, detail: volume.detail,
                        note: notes.isEmpty ? nil : notes.joined(separator: "\n"), problem: devices.failures[volume.disk].map(ExternalVolume.failureText)
                    ) {
                        Button(L10n.tr("%@ 꺼내기", en: "Eject %@", volume.name), systemImage: "eject.fill") { devices.eject(volume) }
                            .disabled(isEjecting)
                            .opacity(isEjecting ? 0 : 1)
                            .overlay { if isEjecting { ProgressView().controlSize(.small) } }
                            .help(siblings ?? L10n.tr("꺼내기", en: "Eject"))
                            .accessibilityHint(siblings ?? "")
                    }
                }
            }
        }
    }

    private var placeholder: String? {
        guard let volumes = devices.volumes else { return L10n.tr("읽는 중", en: "Loading") }
        return volumes.isEmpty ? L10n.tr("연결된 외장 볼륨 없음", en: "No external volumes") : nil
    }

    private func siblings(_ volume: ExternalVolume) -> String? {
        let names = devices.siblings(of: volume).map(\.name)
        return names.isEmpty ? nil : L10n.tr("함께 꺼냄: %@", en: "Also ejects: %@", names.joined(separator: ", "))
    }
}

extension ExternalVolume.Kind {
    var symbol: String {
        switch self {
        case .disk: "externaldrive.fill"
        case .image: "opticaldiscdrive.fill"
        case .network: "externaldrive.connected.to.line.below.fill"
        }
    }

    /// 보통 디스크는 따로 적지 않는다.
    var title: String? {
        switch self {
        case .disk: nil
        case .image: L10n.tr("디스크 이미지", en: "Disk image")
        case .network: L10n.tr("네트워크", en: "Network")
        }
    }
}

extension ExternalVolume {
    var detail: String {
        guard let total, let available else { return kind.title ?? "" }
        return L10n.tr("%@ / %@ 남음", en: "%@ / %@ free", Self.size(available), Self.size(total))
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(L10n.locale))
    }

    static func failureText(_ code: Int) -> String {
        code == fBsyErr
            ? L10n.tr("사용 중인 파일이 있어 꺼내지 못함", en: "Couldn’t eject: files are in use")
            : L10n.tr("꺼내지 못함 (%lld)", en: "Couldn’t eject (%lld)", code)
    }
}

struct DisplaysView: View {
    let displays: [DisplayInfo]

    var body: some View {
        TitledCard(L10n.tr("디스플레이", en: "Displays"), symbol: "display") {
            DeviceList(placeholder: displays.isEmpty ? L10n.tr("읽지 못함") : nil) {
                ForEach(displays) { display in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: display.name).font(.notchBody.weight(.medium)).truncationMode(.middle).help(display.name)
                        Group {
                            Text(verbatim: display.pointsText)
                            if let pixels = display.pixelsText { Text(verbatim: pixels) }
                            if let role = display.role { Text(verbatim: role) }
                        }
                        .font(.notchLabel).monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                    .lineLimit(1)
                    .padding(.bottom, 4)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

extension DisplayInfo {
    var pointsText: String {
        let rate = refreshRate.map { " · \($0.formatted(.number.precision(.fractionLength(0...2)).locale(L10n.locale)))Hz" } ?? ""
        return Self.text(points) + "pt" + rate
    }

    var pixelsText: String? { pixels.map { Self.text($0) + "px" } }

    var role: String? {
        let parts = [isBuiltIn ? L10n.tr("내장", en: "Built-in") : nil, isMain ? L10n.tr("주 화면", en: "Main") : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func text(_ size: CGSize) -> String { "\(Int(size.width))×\(Int(size.height))" }
}
