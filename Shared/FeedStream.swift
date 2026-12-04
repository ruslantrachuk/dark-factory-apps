import Foundation

/// Server-Sent Events, the part the feed uses: `data:` lines make a message (several join with "\n"), a blank line
/// ends it, `:` lines are comments (keep-alives), other fields are ignored. Fed raw bytes in any chunking.
struct SSEParser {
    private var line: [UInt8] = []
    private var data: [String] = []

    mutating func consume(_ chunk: Data) -> [String] {
        var messages: [String] = []
        for byte in chunk {
            guard byte == 0x0A else {
                line.append(byte)
                continue
            }
            if line.last == 0x0D { line.removeLast() }
            if let message = take(String(decoding: line, as: UTF8.self)) { messages.append(message) }
            line.removeAll(keepingCapacity: true)
        }
        return messages
    }

    private mutating func take(_ text: String) -> String? {
        if text.isEmpty {
            defer { data.removeAll() }
            return data.isEmpty ? nil : data.joined(separator: "\n")
        }
        guard text.hasPrefix("data:") else { return nil }  // comments and event/id/retry fields
        var value = text.dropFirst(5)
        if value.first == " " { value = value.dropFirst() }
        data.append(String(value))
        return nil
    }
}

/// `…/status.json` → `…/events`; any other URL gets `/events` appended.
func eventsURL(for feedURL: URL) -> URL {
    if feedURL.lastPathComponent == "status.json" {
        return feedURL.deletingLastPathComponent().appendingPathComponent("events")
    }
    return feedURL.appendingPathComponent("events")
}

/// Seconds to wait before reconnect attempt `n` (0-based): 1, 2, 5, 10, then 30.
func backoffDelay(_ attempt: Int) -> TimeInterval {
    let steps: [TimeInterval] = [1, 2, 5, 10, 30]
    return steps[min(max(attempt, 0), steps.count - 1)]
}

/// One `/events` connection, reconnected with back-off. A server without `/events` (feed version 1, 404) is read
/// from `status.json` once a minute instead.
final class FeedStream {
    enum Event {
        case connected
        case message(Feed)
        case disconnected
        /// 401, or a token the address may not carry: no use retrying fast; the app says so instead of "connection lost".
        case refused(FeedError)
    }

    private let feedURL: URL
    private let token: String?
    private let session: URLSession
    private let onEvent: @MainActor (Event) -> Void
    private var task: Task<Void, Never>?

    init(feedURL: URL, token: String? = nil, session: URLSession? = nil,
         onEvent: @escaping @MainActor (Event) -> Void) {
        self.feedURL = feedURL
        self.token = token
        self.onEvent = onEvent
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            // The server sends a keep-alive every 20 s; silence longer than this means the connection is gone.
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = .infinity
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
    }

    /// The loop holds copies, not the stream: a stream let go of stops, rather than reconnecting forever.
    func start() {
        task?.cancel()
        let connection = Connection(feedURL: feedURL, token: token, session: session, onEvent: onEvent)
        task = Task { await connection.run() }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    deinit { task?.cancel() }
}

private struct Connection {
    let feedURL: URL
    let token: String?
    let session: URLSession
    let onEvent: @MainActor (FeedStream.Event) -> Void

    func run() async {
        var attempt = 0
        if let token, !token.isEmpty, !tokenTravelsSafely(to: feedURL) {
            await onEvent(.refused(.insecureToken))
            return
        }
        while !Task.isCancelled {
            var request = URLRequest(url: eventsURL(for: feedURL))
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            authorize(&request, token: token)
            do {
                let (bytes, response) = try await session.bytes(for: request)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if code == 404 {
                    await legacyPoll()
                    attempt = 0
                    continue
                }
                if code == 401 {
                    await onEvent(.refused(.unauthorized(hadToken: !(token ?? "").isEmpty)))
                    try? await Task.sleep(for: .seconds(backoffDelay(.max)))
                    continue
                }
                guard code == 200 else { throw FeedError.http(code) }
                await onEvent(.connected)
                var parser = SSEParser()
                var chunk = Data()
                for try await byte in bytes {
                    chunk.append(byte)
                    guard byte == 0x0A else { continue }
                    for text in parser.consume(chunk) {
                        guard let feed = try? Feed.decode(Data(text.utf8)) else { continue }
                        attempt = 0
                        await onEvent(.message(feed))
                    }
                    chunk.removeAll(keepingCapacity: true)
                }
            } catch {}
            if Task.isCancelled { return }
            await onEvent(.disconnected)
            try? await Task.sleep(for: .seconds(backoffDelay(attempt)))
            attempt += 1
        }
    }

    /// A version-1 server: one fetch of `status.json`, then a minute before trying `/events` again.
    private func legacyPoll() async {
        switch await FeedClient(url: feedURL, token: token, session: session).fetch() {
        case let .success(feed):
            await onEvent(.connected)
            await onEvent(.message(feed))
        case let .failure(error as FeedError) where error.isRefusal:
            await onEvent(.refused(error))
        case .failure:
            await onEvent(.disconnected)
        }
        try? await Task.sleep(for: .seconds(60))
    }
}
