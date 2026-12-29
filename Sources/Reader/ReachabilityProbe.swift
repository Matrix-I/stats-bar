// ReachabilityProbe.swift — one check that the Internet answers, and how fast: the HTTPS HEAD to Apple's
// captive-portal host that Stats sends by default. NetworkProbePolicy decides when; only while the
// Network popover is open.
//
// A session of its own, so that the connection is kept from one probe to the next and the figure is a
// round trip rather than a handshake, and ephemeral: no cookies and no cache. URLSession would send the
// user's languages and the app's version with the request; both headers are set to fixed values, so what
// is left to tell one Mac from another is the address the request comes from.

import Foundation

enum ReachabilityProbe {
    private static let url = URL(string: "https://captive.apple.com")!
    private static let timeout: TimeInterval = 5

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["Accept-Language": "en", "User-Agent": "StatsBar"]
        return URLSession(configuration: config)
    }()

    /// Whether a task's request went over a connection that was already open. Without metrics it counts
    /// as not: an unknown must not pass for a round trip. @unchecked because both callbacks arrive on
    /// the session's serial delegate queue.
    private final class ConnectionUse: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var reused = false

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didFinishCollecting metrics: URLSessionTaskMetrics) {
            reused = metrics.transactionMetrics.last?.isReusedConnection ?? false
        }
    }

    /// Calls back off the main thread. Answered means a status from 200 to 399.
    static func run(completion: @escaping @Sendable (ProbeOutcome) -> Void) {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let start = DispatchTime.now().uptimeNanoseconds
        let connection = ConnectionUse()
        let task = session.dataTask(with: request) { _, response, error in
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            let status = (response as? HTTPURLResponse)?.statusCode
            let answered = error == nil && status.map { (200...399).contains($0) } == true
            guard answered else { return completion(.failed) }
            completion(connection.reused ? .reusedConnection(latency: elapsed)
                                         : .newConnection(latency: elapsed))
        }
        task.delegate = connection
        task.resume()
    }
}
