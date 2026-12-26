import AppKit
import SwiftUI
import Testing
@testable import MyNotch

/// 개발 모듈 화면. `galleryFolder`가 있을 때만 그린다.
@Suite(.serialized, .enabled(if: galleryFolder != nil))
struct DeveloperGallery {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    static let repositories = ["notchy", "lab-experiment-dashboard-frontend", "졸업논문", "dotfiles", "옛날 과제", "clean"].map { "/Users/me/Projects/\($0)" }

    static func status(_ path: String) throws -> RepositoryStatus {
        if path.hasSuffix("옛날 과제") { throw DeveloperProblem("Git 저장소가 아닙니다") }
        if path.hasSuffix("clean") { return RepositoryStatus(porcelain: "# branch.oid (initial)\0# branch.head main\0") }
        let isLong = path.contains("lab")
        var status = RepositoryStatus(porcelain: "# branch.oid 1\0# branch.head \(isLong ? "feature/realtime-participant-session-monitor" : "main")\0# branch.upstream origin/main\0# branch.ab +2 -\(isLong ? 14 : 0)\0")
        if !path.hasSuffix("dotfiles") { (status.staged, status.changed, status.untracked, status.conflicts) = (2, 13, 1, isLong ? 1 : 0) }
        status.commits = zip(["feat(core): 외부 프로그램 실행기와 비밀 값 가리기를 추가하고 테스트를 보강", "fix: 노치가 닫히지 않는 문제", "docs: 개발 계획", "refactor: 설정", "chore: init"], [600.0, 7200, 90_000, 300_000, 9_000_000])
            .enumerated().map { .init(hash: "40e9e2\($0.offset)", date: Date(timeIntervalSinceNow: -$0.element.1), subject: $0.element.0) }
        return status
    }

    static let ports: [ListeningPort] = [
        (3000, "node", ["*"]), (5000, "ControlCenter", ["*"]), (5173, "node", ["[::1]", "127.0.0.1"]), (5432, "postgres", ["127.0.0.1", "[::1]"]),
        (8080, "com.docker.backend", ["*"]), (8888, "python3.12", ["127.0.0.1"]), (49_721, "rapportd", ["*"]),
    ].map { ListeningPort(port: $0.0, pid: 1200 + pid_t($0.0 % 977), name: $0.1, addresses: $0.2, process: .init(pid: 99_990, uid: getuid(), startedAt: UInt64($0.0))) }

    static let containers = [
        ("web", "nginx:1.27-alpine", "running", "0.0.0.0:8080->80/tcp, [::]:8080->80/tcp"), ("experiment-db", "postgres:16", "running", "127.0.0.1:5432->5432/tcp"),
        ("analytics-pipeline-worker-long-name-1", "registry.example.com/hci-lab/analytics-pipeline-worker:2026.12.1", "restarting", ""),
        ("redis", "redis:7", "exited", ""), ("old-api", "node:18", "dead", ""),
    ].enumerated().map { DockerContainer(id: "\($0.offset)", name: $0.element.0, image: $0.element.1, state: $0.element.2, ports: $0.element.3) }

    static let processes: [RunningProcess] = [("python3.12", 90.0), ("node", 4000), ("swift-frontend-with-a-very-long-executable-name", 9000), ("ollama", 90_000)]
        .enumerated().map { index, item in
            RunningProcess(identity: .init(pid: 81_234 + pid_t(index), uid: getuid(), startedAt: UInt64((Date().timeIntervalSince1970 - item.1) * 1_000_000)), name: item.0)
        }

    static let jobs: [JobReport] = [
        ("make", JobReport.Status.failure, "exit 2", 125.0, 60.0), ("학습", .success, "", 15_780, 1500), ("Claude Code", .info, "리팩터링이 끝났습니다. 바뀐 파일 12개를 확인하세요", 0, 4000),
        ("한국어 음성 합성 모델 3차 미세 조정과 평가", .success, "loss 0.0213", 200_000, 90_000), ("node 끝남", .info, "PID 4312", 620, 100_000),
    ].compactMap { title, status, detail, seconds, ago in JobReport(title: title, status: status, detail: detail, seconds: seconds, date: Date(timeIntervalSinceNow: -ago)) }

    func module(_ part: DeveloperModule.Part, filled: Bool = true, _ edit: (inout DeveloperSystem) -> Void = { _ in }) async throws -> DeveloperModule {
        var system = DeveloperSystem.fake
        system.repository = { try Self.status($0) }
        system.ports = { Self.ports }
        system.docker = { .containers(context: "desktop-linux", Self.containers) }
        system.processes = { Self.processes }
        system.identity = { pid in Self.processes.first { $0.pid == pid }?.identity }
        edit(&system)
        let folder = directory.appending(path: UUID().uuidString)
        if filled {
            try JSONStore<DeveloperModule.Saved>("developer", directory: folder).save(.init(
                repositories: Self.repositories, folders: ["/Users/me/Projects/notchy", "/Users/me/Documents/2026 하반기 연구 과제 실험 자료 모음", "/Users/me/Downloads"],
                hosts: ["me@gpu-server-03.lab.example.ac.kr:2222", "pi", "root@10.0.0.4"].enumerated().compactMap { SSHHost(address: $0.element, name: ["연구실 GPU 서버", "", "NAS"][$0.offset]) }))
        }
        if filled, part == .jobs { try JSONStore<[JobReport]>("developer-jobs", directory: folder).save(Self.jobs) }
        let module = DeveloperModule(directory: folder, defaults: MemoryDefaults(), system: system)
        module.start()
        module.part = part
        return module
    }

    @Test func screens() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        for part in DeveloperModule.Part.allCases {
            try await snapshot("dev-\(part)", [module(part)])
            try await snapshot("dev-\(part)-small", [module(part)], size: .small)
        }
        let long = try await module(.repositories)
        long.selectedRepository = Self.repositories[1]
        try await snapshot("dev-repo-long-small", [long], size: .small)
        let failed = try await module(.repositories)
        failed.selectedRepository = Self.repositories[4]
        try await snapshot("dev-repo-failed", [failed])
        let initial = try await module(.repositories)
        initial.selectedRepository = Self.repositories[5]
        try await snapshot("dev-repo-initial", [initial])
        try await snapshot("dev-large", [module(.repositories)], size: .large)
    }

    @Test func jobs() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let module = try await module(.jobs)
        module.watch(Self.processes[1])
        try await snapshot("dev-jobs-watching-small", [module], size: .small)
        try await snapshot("dev-jobs-empty-small", [self.module(.jobs, filled: false)], size: .small)
        let refused = try await self.module(.jobs)
        Task { try? await Task.sleep(for: .milliseconds(120)); _ = refused.watch(pid: "99999") }
        try await snapshot("dev-jobs-refused-small", [refused], size: .small, wait: .milliseconds(500))

        // 설정 화면의 아래쪽
        let view = NSHostingView(rootView: module.settingsView!.frame(width: 680, height: 760))
        view.frame = CGRect(x: 0, y: 0, width: 680, height: 760)
        let window = NSWindow(contentRect: view.frame.offsetBy(dx: -9000, dy: -9000), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: #require(galleryFolder).appending(path: "dev-settings.png"))
        defer { L10n.language = .system }
        try await snapshot("dev-jobs-watching-small-en", [module], size: .small, language: .en)
    }

    @Test func messages() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try await snapshot("dev-empty-repositories", [module(.repositories, filled: false)])
        try await snapshot("dev-empty-terminal-small", [module(.terminal, filled: false)], size: .small)
        try await snapshot("dev-no-git-small", [module(.repositories) { $0.hasGit = { false } }], size: .small)
        try await snapshot("dev-no-ports", [module(.ports) { $0.ports = { [] } }])
        try await snapshot("dev-docker-missing", [module(.docker) { $0.docker = { .notInstalled } }])
        try await snapshot("dev-docker-stopped", [module(.docker) { $0.docker = { .notRunning(context: "desktop-linux") } }])
        try await snapshot("dev-docker-remote-small", [module(.docker) { $0.docker = { .remote(context: "lab", host: "ssh://•••@server") } }], size: .small)
        try await snapshot("dev-docker-failed-small", [module(.docker) { $0.docker = { throw ProcessRunner.Failure.timedOut } }], size: .small)

        for (name, isForced) in [("confirm", false), ("force", true)] {
            let module = try await module(.ports) { $0.identity = { ProcessIdentity(pid: $0, uid: getuid(), startedAt: UInt64(Self.ports[2].port)) }; $0.signal = { _, _ in 0 } }
            // 펼칠 때 확인 요청이 지워지므로 펼친 뒤에 누른다.
            Task {
                try? await Task.sleep(for: .milliseconds(120))
                module.askToTerminate(Self.ports[2])
                if isForced { module.confirmTermination() }
            }
            try await snapshot("dev-ports-\(name)", [module], wait: .milliseconds(600))
        }
        let refused = try await module(.terminal)
        Task { try? await Task.sleep(for: .milliseconds(120)); _ = refused.addHost("me:pw@host") }
        try await snapshot("dev-terminal-refused-small", [refused], size: .small, wait: .milliseconds(500))
    }
}
