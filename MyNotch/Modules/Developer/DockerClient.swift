import Foundation

nonisolated struct DockerContainer: Identifiable, Equatable, Sendable, Decodable {
    var id: String
    var name: String
    var image: String
    var state: String
    var ports: String

    private enum CodingKeys: String, CodingKey { case id = "ID", name = "Names", image = "Image", state = "State", ports = "Ports" }

    var isRunning: Bool { state == "running" }

    /// `0.0.0.0:5432->5432/tcp, [::]:5432->5432/tcp`에서 이 Mac으로 연결된 것만 `5432→5432`로 줄인다.
    var mappedPorts: [String] {
        var result: [String] = []
        for item in ports.components(separatedBy: ", ") {
            let sides = item.components(separatedBy: "->")
            guard sides.count == 2, let host = sides[0].split(separator: ":").last, let container = sides[1].split(separator: "/").first else { continue }
            let text = "\(host)→\(container)"
            if !result.contains(text) { result.append(text) }
        }
        return result
    }
}

nonisolated enum DockerStatus: Equatable, Sendable {
    case notInstalled
    /// 현재 컨텍스트가 이 Mac의 소켓이 아니다. 네트워크를 쓰게 되므로 조회하지 않는다.
    case remote(context: String, host: String)
    case notRunning(context: String)
    case containers(context: String, [DockerContainer])
}

/// Docker CLI로 컨테이너 목록만 읽는다. Docker를 켜거나 컨테이너를 바꾸지 않는다.
nonisolated struct DockerClient: Sendable {
    var paths = [
        NSHomeDirectory() + "/.docker/bin/docker", "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
        "/Applications/Docker.app/Contents/Resources/bin/docker",
    ]
    var timeout = Duration.seconds(8)

    private struct Context: Decodable {
        struct Endpoint: Decodable { var Host: String }
        var Name: String
        var Endpoints: [String: Endpoint]
    }

    @concurrent func status() async throws -> DockerStatus {
        guard let docker = paths.first(where: FileManager.default.isExecutableFile) else { return .notInstalled }
        let runner = ProcessRunner(allowed: [docker])
        // 앱의 환경 변수를 물려주지 않으므로 DOCKER_HOST는 쓰이지 않는다. 컨텍스트 조회는 설정 파일만 읽는다.
        let inspected = try await runner.run(docker, ["context", "inspect", "--format", "{{json .}}"], timeout: timeout)
        guard inspected.status == 0, let context = try? JSONDecoder().decode(Context.self, from: Data(inspected.text.utf8)),
              let host = context.Endpoints["docker"]?.Host
        else { throw DeveloperProblem(output: inspected, fallback: L10n.tr("Docker 컨텍스트를 읽지 못했습니다")) }
        let name = Redactor.redact(context.Name)
        guard host.hasPrefix("unix://") else { return .remote(context: name, host: Redactor.redact(host)) }

        // 그 사이 컨텍스트가 원격으로 바뀌어도 방금 확인한 소켓만 쓴다.
        let output = try await runner.run(docker, ["--host", host, "ps", "-a", "--format", "json"], timeout: timeout)
        guard output.status == 0 else {
            if output.errorText.localizedCaseInsensitiveContains("connect to the docker") { return .notRunning(context: name) }
            throw DeveloperProblem(output: output, fallback: L10n.tr("Docker 상태를 읽지 못했습니다"))
        }
        guard !output.isTruncated else { throw DeveloperProblem(L10n.tr("컨테이너가 너무 많아 읽지 못했습니다")) }
        return .containers(context: name, try Self.parse(output.text))
    }

    /// 한 줄에 컨테이너 하나인 JSON. 실행 중인 것이 먼저 온다.
    static func parse(_ text: String) throws -> [DockerContainer] {
        let items = try text.split(separator: "\n").map { line in
            guard var item = try? JSONDecoder().decode(DockerContainer.self, from: Data(line.utf8)) else {
                throw DeveloperProblem(L10n.tr("Docker의 응답을 이해하지 못했습니다"))
            }
            (item.name, item.image) = (Redactor.redact(item.name), Redactor.redact(item.image))
            return item
        }
        return items.filter(\.isRunning) + items.filter { !$0.isRunning }
    }
}
