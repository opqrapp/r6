import Foundation
import Network

/// One browser round trip. Only the loopback interface is bound, even on a shared Wi-Fi network.
@MainActor
final class OAuthCallback {
    private let listener: NWListener
    private let state: String
    private var pending: CheckedContinuation<String, Error>?
    private var timer: Task<Void, Never>?
    private var connections = [ObjectIdentifier: NWConnection]()
    private var closed = false
    private var listening = false
    private static let limit = 16 << 10

    init(state: String) throws {
        self.state = state
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> String {
        listener.stateUpdateHandler = { [weak self] update in
            Task { @MainActor [weak self] in self?.update(update) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                guard let self else { connection.cancel(); return }
                accept(connection)
            }
        }
        listener.start(queue: .main)
        return try await wait(seconds: 10)
    }

    private func update(_ update: NWListener.State) {
        guard !closed else { return }
        switch update {
        case .ready:
            guard let port = listener.port, !listening else { return }
            listening = true
            resolve(.success("http://127.0.0.1:\(port.rawValue)/callback"))
        case .failed, .cancelled: close(.failure(AccountError.browser))
        default: break
        }
    }

    func receive(until deadline: Date) async throws -> String {
        guard listening, !closed else { throw AccountError.browser }
        return try await wait(seconds: min(600, deadline.timeIntervalSinceNow))
    }

    private func wait(seconds: Double) async throws -> String {
        guard seconds > 0 else { throw AccountError.timeout }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                precondition(pending == nil)
                pending = continuation
                timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(seconds)) }
                    catch { return }
                    self?.close(.failure(AccountError.timeout))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.close() }
        }
    }

    private func resolve(_ result: Result<String, Error>) {
        timer?.cancel()
        timer = nil
        pending?.resume(with: result)
        pending = nil
    }

    func close(_ result: Result<String, Error> = .failure(CancellationError())) {
        guard !closed else { return }
        closed = true
        listener.cancel()
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        resolve(result)
    }

    private func accept(_ connection: NWConnection) {
        guard !closed, listening, pending != nil, connections.count < 8 else {
            connection.cancel()
            return
        }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: .main)
        read(connection, header: Data())
    }

    private func read(_ connection: NWConnection, header: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.limit) { [weak self] data, _, ended, _ in
            Task { @MainActor [weak self] in
                guard let self, let port = listener.port,
                      connections[ObjectIdentifier(connection)] != nil else { return }
                var buffer = header
                if let data { buffer.append(data) }
                if buffer.count <= Self.limit, let range = buffer.range(of: Data("\r\n\r\n".utf8)),
                   let request = String(data: buffer[..<range.lowerBound], encoding: .utf8) {
                    let result = Self.parse(request, port: port.rawValue, state: state)
                    reply(connection, result: result)
                } else if data != nil, !ended, buffer.count < Self.limit {
                    read(connection, header: buffer)
                } else {
                    reply(connection, result: nil)
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, result: Result<String, Error>?) {
        connections.removeValue(forKey: ObjectIdentifier(connection))
        let status = result == nil ? "400 Bad Request" : "200 OK"
        let body = result == nil ? "로그인 요청을 확인할 수 없습니다." : "이 탭을 닫고 \(AppChannel.productName)로 돌아가세요."
        let response = "HTTP/1.1 \(status)\r\nConnection: close\r\nCache-Control: no-store\r\n" +
            "Content-Type: text/plain; charset=utf-8\r\nReferrer-Policy: no-referrer\r\n" +
            "Content-Length: \(body.utf8.count)\r\n\r\n" + body
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        if let result { close(result) }
    }

    // Ignore unrelated requests (including favicon probes) without consuming the real callback.
    static func parse(_ request: String, port: UInt16, state: String) -> Result<String, Error>? {
        let lines = request.components(separatedBy: "\r\n")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard let line = lines.first, hosts.count == 1,
              hosts.first?.dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(port)"
        else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2] == "HTTP/1.1",
              parts[1].hasPrefix("/callback?"), let url = URLComponents(string: String(parts[1])),
              url.fragment == nil, let items = url.queryItems,
              items.filter({ $0.name == "state" }) == [URLQueryItem(name: "state", value: state)]
        else { return nil }
        let codes = items.filter { $0.name == "code" }
        let errors = items.filter { $0.name == "error" }
        if codes.isEmpty, errors.count == 1 {
            if errors.first?.value == "access_denied" { return .failure(CancellationError()) }
            return .failure(AccountError.authentication)
        }
        guard errors.isEmpty, codes.count == 1, let code = codes.first?.value,
              (1...4096).contains(code.utf8.count), code.utf8.allSatisfy({ (33...126).contains($0) })
        else { return nil }
        return .success(code)
    }
}
