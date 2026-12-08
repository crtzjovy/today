import Foundation

// Small helpers for talking to the free web services Vyrel uses (Deezer, Apple charts, LRCLIB, Internet Archive, ccMixter, AudD).
enum Net {
    static let userAgent = "Vyrel/1.0 (iPhone music library)"

    static let queryValueSet: CharacterSet = {
        var c = CharacterSet.alphanumerics
        c.insert(charactersIn: "-._~")
        return c
    }()

    static func enc(_ s: String) -> String {
        return s.addingPercentEncoding(withAllowedCharacters: queryValueSet) ?? s
    }

    static func request(_ url: URL, timeout: TimeInterval = 10) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return r
    }

    static func data(_ urlString: String, timeout: TimeInterval = 10) async throws -> Data {
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }
        let (d, resp) = try await URLSession.shared.data(for: request(url, timeout: timeout))
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.badServerResponse) }
        return d
    }

    static func json(_ urlString: String, timeout: TimeInterval = 10) async throws -> Any {
        let d = try await data(urlString, timeout: timeout)
        return try JSONSerialization.jsonObject(with: d, options: [])
    }

    static func str(_ d: [String: Any]?, _ key: String) -> String {
        guard let d = d, let v = d[key] else { return "" }
        if let s = v as? String { return s }
        if let a = v as? [Any], let f = a.first { return "\(f)" }
        if v is NSNull { return "" }
        return "\(v)"
    }

    static func dict(_ o: Any?) -> [String: Any]? { return o as? [String: Any] }
    static func array(_ o: Any?) -> [[String: Any]] { return (o as? [Any])?.compactMap { $0 as? [String: Any] } ?? [] }

    static func isOfflineError(_ e: Error) -> Bool {
        let c = (e as NSError).code
        return [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
                NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed].contains(c)
    }

    static func friendlyError(_ e: Error) -> String {
        if isOfflineError(e) { return "No internet connection. Check Wi-Fi or mobile data and try again." }
        return "The service did not answer (\(e.localizedDescription)). Try again in a moment."
    }
}
