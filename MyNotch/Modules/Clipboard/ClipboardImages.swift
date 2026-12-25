import CryptoKit
import ImageIO
import SwiftUI

nonisolated struct PasteboardImage: Equatable, Sendable {
    let png: Data
    let width: Int
    let height: Int

    /// 압축을 풀었을 때 메모리를 지나치게 쓰는 이미지를 막는다.
    static let maxPixels = 100_000_000

    /// 내용으로 만든 이름이라 같은 이미지는 같은 파일이 된다.
    var fileName: String { SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() + ".png" }

    /// 이미지로 읽을 수 없으면 `nil`.
    static func size(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }
}

/// 이미지 기록을 항목마다 파일 하나로 보관한다.
nonisolated struct ImageFolder: Sendable {
    let url: URL

    @concurrent func save(_ data: Data, name: String) async throws {
        let files = FileManager.default
        try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = url.appending(path: name).path
        guard files.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            try? files.removeItem(atPath: path)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    @concurrent func load(_ name: String) async -> Data? {
        try? Data(contentsOf: url.appending(path: name))
    }

    @concurrent func thumbnail(_ name: String) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url.appending(path: name) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 지우지 못한 파일이 있으면 `false`.
    func remove(_ names: some Sequence<String>) -> Bool {
        names.reduce(true) { ok, name in
            let path = url.appending(path: name).path
            try? FileManager.default.removeItem(atPath: path)
            return ok && !FileManager.default.fileExists(atPath: path)
        }
    }

    /// 기록에 없는 파일을 지운다. 저장 도중 앱이 끝나면 남을 수 있다.
    func removeAll(except names: Set<String>) -> Bool {
        remove(((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter { !names.contains($0) })
    }
}

struct ClipboardThumbnail: View {
    let name: String
    let folder: ImageFolder
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                Theme.raised
            }
        }
        .frame(width: 48, height: 30)
        .clipShape(.rect(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.hairline) }
        .task(id: name) { image = await folder.thumbnail(name) }
    }
}
