//
//  SwiggyLoopbackCallback.swift
//  CraveCircle (AICookBook)
//
//  Swiggy sends the sign-in back to http://localhost:8787/callback (the only return address it
//  allows before our app is whitelisted). On a phone, localhost is the phone itself, so while the
//  sign-in sheet is open the app listens there, on the loopback interface only (nothing else on
//  the network can reach it). It hands the one-time code to the CraveCircle bridge, which
//  finishes the sign-in, and sends the sheet on to cravecircle://swiggy/connected. This is the
//  standard loopback redirect for native apps (RFC 8252, section 7.3).
//
//  The Simulator doesn't need it: there localhost is the Mac, where the tunnel to the bridge
//  already listens.
//

import Foundation
import Network

final class SwiggyLoopbackCallback: @unchecked Sendable {
    static let port: NWEndpoint.Port = 8787
    private let listener: NWListener
    private let queue = DispatchQueue(label: "swiggy.loopback")
    private let bridgeCallback: URL

    /// Starts listening; nil when the port can't be opened (sign-in then shows its own error).
    init?(bridgeBase: URL) {
        guard let host = bridgeBase.host(), host != "localhost", host != "127.0.0.1" else { return nil }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters, on: Self.port) else { return nil }
        self.listener = listener
        self.bridgeCallback = bridgeBase.appendingPathComponent("callback")
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            // "GET /callback?code=...&state=... HTTP/1.1"
            let target = request.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            guard target.hasPrefix("/callback") else {
                self.reply(connection, status: "404 Not Found", location: nil)
                return
            }
            let query = target.split(separator: "?", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
            Task {
                let location = await self.finish(query: query)
                self.reply(connection, status: "302 Found", location: location)
            }
        }
    }

    /// Passes Swiggy's answer to the bridge and returns where the sheet should go next.
    private func finish(query: String) async -> String {
        let failed = "cravecircle://swiggy/connected?error=failed"
        guard var parts = URLComponents(url: bridgeCallback, resolvingAgainstBaseURL: false) else { return failed }
        parts.percentEncodedQuery = query.isEmpty ? nil : query
        guard let url = parts.url else { return failed }
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse,
              let location = http.value(forHTTPHeaderField: "Location"),
              location.hasPrefix("cravecircle://") else { return failed }
        return location
    }

    private func reply(_ connection: NWConnection, status: String, location: String?) {
        var head = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n"
        if let location { head += "Location: \(location)\r\n" }
        head += "\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// The bridge answers with a redirect to cravecircle://; read it instead of following it.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
