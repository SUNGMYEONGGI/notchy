import Foundation

/// 파일의 원하는 곳만 읽는다. 손상된 파일이 엉뚱한 위치나 길이를 적어 두었으면 읽는 대신 `nil`을 돌려준다.
nonisolated struct ByteReader {
    let size: UInt64
    private let file: FileHandle

    init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        size = try file.seekToEnd()
    }

    func contains(_ offset: UInt64, count: UInt64) -> Bool { offset <= size && count <= size - offset }

    func bytes(at offset: UInt64, count: Int) throws -> [UInt8]? {
        guard count >= 0, contains(offset, count: UInt64(count)) else { return nil }
        guard count > 0 else { return [] }
        try file.seek(toOffset: offset)
        guard let data = try file.read(upToCount: count), data.count == count else { return nil }
        return Array(data)
    }
}

extension Array<UInt8> {
    /// `offset`부터 `count`바이트를 부호 없는 정수로 읽는다. 범위는 부르는 쪽이 확인한다.
    nonisolated func number(_ offset: Int, _ count: Int, bigEndian: Bool = false) -> UInt64 {
        let bytes = self[offset..<offset + count]
        return bigEndian ? bytes.reduce(0) { $0 << 8 | UInt64($1) } : bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }
}
