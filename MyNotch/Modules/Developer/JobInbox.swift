import Darwin
import Foundation

/// 끝난 작업 하나. 다른 프로그램이 보낸 글이므로 다듬은 값만 담고, 보여 주기만 한다.
nonisolated struct JobReport: Codable, Equatable, Identifiable, Sendable {
    enum Status: String, Codable, Sendable { case success, failure, info }

    var id = UUID()
    var title: String
    var status: Status
    var detail: String
    var seconds: Double?
    var date: Date

    /// 제목에 보여 줄 글자가 없으면 `nil`.
    init?(title: String, status: Status, detail: String = "", seconds: Double? = nil, date: Date = Date()) {
        self.title = String(Redactor.redact(Self.plain(String(title.prefix(Self.scanLimit)))).prefix(80))
        guard !self.title.isEmpty else { return nil }
        self.status = status
        // 오류는 대개 마지막에 있으므로 뒤쪽을 남긴다.
        self.detail = Redactor.redact(Self.plain(String(detail.suffix(Self.scanLimit))), limit: 300)
        self.seconds = seconds.flatMap { (1...31_536_000).contains($0) ? $0 : nil }
        self.date = min(date, Date())
    }

    /// 비밀 값을 찾는 식은 긴 글에서 느려진다. 개인 키 하나가 통째로 들어갈 만큼만 본다.
    private static let scanLimit = 8000

    /// 제어 문자와 글자 방향을 뒤집는 문자를 빼고 한 줄로 만든다.
    private static func plain(_ text: String) -> String {
        let hidden: Set<UInt32> = [0x061C, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2066, 0x2067, 0x2068, 0x2069]
        return text.unicodeScalars
            .split { $0.properties.generalCategory == .control || $0 == " " || hidden.contains($0.value) }
            .map(String.init).joined(separator: " ")
    }

    var headline: String {
        switch status {
        case .success: L10n.tr("%@ 완료", en: "%@ finished", title)
        case .failure: L10n.tr("%@ 실패", en: "%@ failed", title)
        case .info: title
        }
    }

    var symbol: String {
        switch status {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.circle.fill"
        case .info: "bell.fill"
        }
    }

    var elapsed: String? {
        seconds.map {
            Duration.seconds($0).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2).locale(L10n.locale))
        }
    }
}

/// 다른 프로그램이 완료 알림을 놓는 폴더. 형식과 규약은 `Scripts/mynotch-notify`에 있다.
/// 쓰는 쪽은 숨김 임시 파일에 다 쓴 뒤 `*.json`으로 이름을 바꾼다. 여기서는 `*.json`만 보고 나머지는 건드리지 않는다.
nonisolated struct JobInbox: Sendable {
    let folder: URL
    static let maxBytes = 64 * 1024

    private struct Message: Decodable {
        var title: String
        var status: String?
        var detail: String?
        var seconds: Double?
    }

    /// 이 사용자만 쓸 수 있는 폴더를 준비한다. 다른 곳을 가리키는 링크면 쓰지 않는다.
    func prepare() -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let directory = open() else { return false }
        defer { close(directory) }
        return fchmod(directory, 0o700) == 0
    }

    /// 파일을 읽고 지운다. 링크, 남의 파일, 큰 파일은 읽지도 지우지도 않는다.
    @concurrent func drain(limit: Int = 50) async -> (reports: [JobReport], hasMore: Bool) {
        guard let directory = open() else { return ([], false) }
        defer { close(directory) }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.sorted()
        var reports: [JobReport] = [], count = 0
        for name in names {
            guard count < limit else { return (reports, true) }
            guard let (data, date) = read(name, in: directory) else { continue }
            // 지우지 못한 파일을 알리면 볼 때마다 다시 알리게 된다.
            guard unlinkat(directory, name, 0) == 0 else { continue }
            count += 1
            // 글자 중간이 잘렸어도 나머지는 읽는다.
            guard let message = try? JSONDecoder().decode(Message.self, from: Data(String(decoding: data, as: UTF8.self).utf8)),
                  let report = JobReport(
                    title: message.title, status: message.status.flatMap(JobReport.Status.init) ?? .info,
                    detail: message.detail ?? "", seconds: message.seconds, date: date)
            else {
                NSLog("MyNotch: 알림함에서 형식이 맞지 않는 파일을 버림")
                continue
            }
            reports.append(report)
        }
        return (reports, false)
    }

    private func open() -> Int32? {
        let directory = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { return nil }
        var info = stat()
        guard fstat(directory, &info) == 0, info.st_uid == getuid() else {
            close(directory)
            return nil
        }
        return directory
    }

    private func read(_ name: String, in directory: Int32) -> (Data, Date)? {
        // 파이프를 열 때 멈추지 않도록 O_NONBLOCK을 쓴다.
        let descriptor = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= Self.maxBytes,
              let data = try? file.read(upToCount: Self.maxBytes + 1), !data.isEmpty, data.count <= Self.maxBytes else { return nil }
        return (data, Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
    }
}
