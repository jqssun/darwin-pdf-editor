import Foundation
import Network

struct HTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()

    static func json(_ value: JSON, headers: [String: String] = [:]) -> HTTPResponse {
        HTTPResponse(status: 200, headers: headers.merging(["Content-Type": "application/json"]) { $1 }, body: value.data)
    }

    private static let _reasons = [
        200: "OK", 202: "Accepted", 400: "Bad Request", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 415: "Unsupported Media Type"
    ]

    fileprivate func _encoded(closing: Bool) -> Data {
        var lines = ["HTTP/1.1 \(status) \(Self._reasons[status] ?? "Status")"]
        let fields = headers.merging(["Content-Length": "\(body.count)", "Connection": closing ? "close" : "keep-alive"]) { $1 }
        lines += fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }
}

final class HTTPServer: @unchecked Sendable {
    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let listener: NWListener
    private let queue = DispatchQueue(label: "app.mlop.pdfeditor.http")
    private let handler: Handler

    init(port: UInt16, handler: @escaping Handler) throws {
        guard let port = NWEndpoint.Port(rawValue: port) else { throw NWError.posix(.EINVAL) }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
        self.handler = handler
    }

    func start(_ changed: @escaping @Sendable (NWListener.State) -> Void) {
        listener.stateUpdateHandler = changed
        listener.newConnectionHandler = { [queue, handler] connection in
            _Connection(connection: connection, queue: queue, handler: handler).start()
        }
        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
    }
}

private final class _Connection: @unchecked Sendable {
    private static let limit = 64 << 20

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let handler: HTTPServer.Handler
    private var buffer = Data()

    init(connection: NWConnection, queue: DispatchQueue, handler: @escaping HTTPServer.Handler) {
        self.connection = connection
        self.queue = queue
        self.handler = handler
    }

    func start() {
        connection.start(queue: queue)
        _receive()
    }

    private func _receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [self] data, _, complete, error in
            if let data { buffer.append(data) }
            switch _parse() {
            case let .request(request): _serve(request)
            case .incomplete where error == nil && !complete && buffer.count < Self.limit: _receive()
            case .incomplete, .invalid: connection.cancel()
            }
        }
    }

    private func _serve(_ request: HTTPRequest) {
        let closing = request.header("Connection")?.lowercased() == "close"
        Task { [self] in
            let response = await handler(request)
            connection.send(content: response._encoded(closing: closing), completion: .contentProcessed { [self] error in
                if closing || error != nil { connection.cancel() } else { queue.async { self._next() } }
            })
        }
    }

    private func _next() {
        if case let .request(request) = _parse() { _serve(request) } else { _receive() }
    }

    private enum _Parsed {
        case request(HTTPRequest)
        case incomplete
        case invalid
    }

    private func _parse() -> _Parsed {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        let lines = String(decoding: buffer[buffer.startIndex ..< end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines.first?.split(separator: " ") ?? []
        guard start.count >= 2 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let rest = buffer[end.upperBound...]
        let body: Data
        let consumed: Int
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            switch Self._chunks(rest) {
            case let .some(.some(chunked)): (body, consumed) = chunked
            case .some(nil): return .invalid
            case nil: return .incomplete
            }
        } else {
            guard let length = Int(headers["content-length"] ?? "0"), (0 ... Self.limit).contains(length) else { return .invalid }
            guard rest.count >= length else { return .incomplete }
            body = Data(rest.prefix(length))
            consumed = length
        }
        buffer = Data(rest.dropFirst(consumed))
        let path = String(start[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        return .request(HTTPRequest(method: String(start[0]), path: path, headers: headers, body: body))
    }

    private static func _chunks(_ data: Data) -> (Data, Int)?? {
        var body = Data()
        var index = data.startIndex
        while let line = data[index...].range(of: Data("\r\n".utf8)) {
            let field = String(decoding: data[index ..< line.lowerBound], as: UTF8.self).split(separator: ";").first ?? ""
            guard let size = Int(field.trimmingCharacters(in: .whitespaces), radix: 16), (0 ... limit).contains(size) else { return .some(nil) }
            let chunk = line.upperBound
            guard data.distance(from: chunk, to: data.endIndex) >= size + 2 else { return nil }
            if size == 0 { return (body, data.distance(from: data.startIndex, to: chunk + 2)) }
            body.append(data[chunk ..< chunk + size])
            index = chunk + size + 2
        }
        return nil
    }
}
