import CoreImage.CIFilterBuiltins
import SwiftUI

/// QR 코드를 이 Mac에서만 만든다. 주소에 토큰이 있을 수 있어 파일이나 로그에 남기지 않는다.
nonisolated enum QRCode {
    /// 가장 큰 QR 코드에 들어가는 바이트 수(오류 정정 L).
    static let maxBytes = 2953

    /// 칸 하나가 1픽셀이고 규격대로 사방에 흰 여백 4칸이 있는 이미지. 너무 길면 `nil`.
    @concurrent static func image(of text: String) async -> CGImage? {
        guard text.utf8.count <= maxBytes else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        // 화면에서 바로 찍으므로 손상에 대비하기보다 칸을 크게 한다.
        filter.correctionLevel = "L"
        guard let code = filter.outputImage else { return nil }
        // 필터가 만든 이미지에는 여백이 1칸만 있다.
        let area = code.extent.insetBy(dx: -3, dy: -3)
        return CIContext().createCGImage(code.composited(over: CIImage(color: .white).cropped(to: area)), from: area)
    }

    /// 다른 앱에 붙여 넣어도 흐려지지 않게 정수 배로 키운 1024픽셀 이상의 PNG.
    @concurrent static func png(_ image: CGImage) async -> Data? {
        enlarged(image, by: 1023 / image.width + 1).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// 칸의 경계가 흐려지지 않게 정수 배로 키운다.
    static func enlarged(_ image: CGImage, by scale: Int) -> CGImage? {
        let side = image.width * scale
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }
}

struct ClipQRView: View {
    let text: String
    let module: ClipboardModule
    let close: () -> Void

    @State private var image: CGImage?
    @State private var isTooLong = false
    @State private var isCopied = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if isTooLong {
                ModuleMessage(
                    symbol: "qrcode", title: L10n.tr("QR 코드로 만들기에는 너무 깁니다", en: "Too long for a QR code"),
                    detail: L10n.tr("QR 코드에는 %lld바이트까지 들어갑니다", en: "A QR code holds up to %lld bytes", QRCode.maxBytes)) { closeButton }
            } else {
                HStack(spacing: 16) {
                    code
                    description
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .card()
        .task(id: text) {
            image = await QRCode.image(of: text)
            isTooLong = image == nil
        }
    }

    private var code: some View {
        GeometryReader { geometry in
            // 화면 픽셀에 딱 맞는 크기로 만들어 두고 그대로 그린다. SwiftUI가 키우면 경계가 번질 수 있다.
            let pixels = Int(min(geometry.size.width, geometry.size.height) * displayScale)
            if let image, let shown = QRCode.enlarged(image, by: max(1, pixels / image.width)) {
                Image(shown, scale: displayScale, label: Text(verbatim: L10n.tr("QR 코드", en: "QR code")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(.white, in: .rect(cornerRadius: 8, style: .continuous))
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: L10n.tr("QR 코드", en: "QR Code")).font(.notchTitle).accessibilityAddTraits(.isHeader)
            Text(verbatim: text.oneLine).font(.notchBody).lineLimit(4).truncationMode(.middle)
            Text(verbatim: L10n.tr("이 Mac에서만 만들고 저장하지 않습니다", en: "Made on this Mac and not saved"))
                .font(.notchLabel).foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Button(isCopied ? L10n.tr("복사됨") : L10n.tr("이미지로 복사", en: "Copy as Image")) {
                    guard let image else { return }
                    Task { isCopied = await module.copyQR(image) }
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(image == nil)
                closeButton.buttonStyle(PillButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }

    private var closeButton: some View { Button(L10n.tr("닫기"), action: close) }
}
