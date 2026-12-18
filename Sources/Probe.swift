import Foundation

enum Target: String, CaseIterable, Hashable, Sendable {
    case apple = "captive.apple.com"
    case cloudflare = "cp.cloudflare.com"
    case chatGPT = "chatgpt.com"
    case claude = "claude.ai"
    case gemini = "gemini.google.com"
    case antigravity = "cloudcode-pa.googleapis.com"

    static let controls: [Self] = [.apple, .cloudflare]
    static let platforms: [Self] = [.chatGPT, .claude, .gemini, .antigravity]

    var url: URL {
        switch self {
        case .apple: URL(string: "https://captive.apple.com/hotspot-detect.html")!
        case .cloudflare: URL(string: "https://cp.cloudflare.com/generate_204")!
        case .chatGPT: URL(string: "https://chatgpt.com/")!
        case .claude: URL(string: "https://claude.ai/")!
        case .gemini: URL(string: "https://gemini.google.com/")!
        case .antigravity: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
        }
    }

    var name: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .antigravity: "Antigravity"
        default: rawValue
        }
    }

    var siteURL: URL? {
        switch self {
        case .chatGPT: URL(string: "https://chatgpt.com/")
        case .claude: URL(string: "https://claude.ai/")
        case .gemini: URL(string: "https://gemini.google.com/")
        case .antigravity: URL(string: "https://antigravity.google/")
        default: nil
        }
    }

    func confirmsInternet(_ result: ProbeResult?) -> Bool {
        switch self {
        case .apple: result?.statusCode == 200
        case .cloudflare: result?.statusCode == 204
        default: false
        }
    }
}

enum Signal: Equatable, Sendable {
    case pending, good, limited, failed

    var symbol: String {
        switch self {
        case .pending: "circle.dotted"
        case .good: "checkmark.circle.fill"
        case .limited: "exclamationmark.triangle.fill"
        case .failed: "xmark.circle.fill"
        }
    }
}

enum ProbeResult: Equatable, Sendable {
    case http(Int, milliseconds: Int)
    case antigravity(httpCode: Int, milliseconds: Int, regionBlocked: Bool, regionChecked: Bool)
    case failure(URLError.Code)

    var statusCode: Int? {
        if case let .http(code, _) = self { return code }
        return nil
    }

    func display(_ loc: Localizer = .chinese) -> (signal: Signal, text: String, detail: String) {
        switch self {
        case let .http(code, milliseconds):
            let detail = "HTTP \(code) · \(milliseconds) ms"
            switch code {
            case 200..<300: return (.good, loc.t("可达", "Reachable"), detail)
            case 300..<400: return (.good, loc.t("有响应 · 重定向", "Responds · Redirect"), detail)
            case 401, 403, 451: return (.limited, loc.t("有响应 · 访问受限", "Responds · Access limited"), detail)
            case 407: return (.limited, loc.t("代理需认证", "Proxy auth required"), detail)
            case 429: return (.limited, loc.t("有响应 · 请求受限", "Responds · Rate limited"), detail)
            case 511: return (.limited, loc.t("网络需登录", "Network login required"), detail)
            case 500..<600: return (.limited, loc.t("有响应 · 服务异常", "Responds · Server error"), detail)
            default: return (.limited, loc.t("有响应", "Responds"), detail)
            }
        case let .antigravity(code, milliseconds, regionBlocked, regionChecked):
            let detail = "HTTP \(code) · \(milliseconds) ms"
            if regionBlocked {
                return (.limited, loc.t("地区受限", "Region blocked"), loc.t("出口被 Google 限制", "Exit blocked by Google"))
            }
            switch code {
            case 200..<500:
                return regionChecked
                    ? (.good, loc.t("可达", "Reachable"), detail)
                    : (.limited, loc.t("有响应 · 地区未确认", "Responds · Region unconfirmed"), detail)
            case 500..<600: return (.limited, loc.t("有响应 · 服务异常", "Responds · Server error"), detail)
            default: return (.limited, loc.t("有响应", "Responds"), detail)
            }
        case let .failure(code):
            let detail: String
            switch code {
            case .cannotFindHost, .dnsLookupFailed: detail = loc.t("DNS 解析失败", "DNS lookup failed")
            case .timedOut: detail = loc.t("请求超时", "Request timed out")
            case .notConnectedToInternet: detail = loc.t("网络不可用", "Network unavailable")
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
                 .clientCertificateRejected, .clientCertificateRequired: detail = loc.t("TLS 或证书错误", "TLS or certificate error")
            case .cannotConnectToHost: detail = loc.t("无法连接主机", "Cannot connect to host")
            case .networkConnectionLost: detail = loc.t("连接中断", "Connection interrupted")
            case .userAuthenticationRequired, .userCancelledAuthentication:
                return (.limited, loc.t("有响应 · 需认证", "Responds · Auth required"), loc.t("认证挑战", "Authentication challenge"))
            default: detail = loc.t("请求失败（\(code.rawValue)）", "Request failed (\(code.rawValue))")
            }
            return (.failed, loc.t("连接失败", "Connection failed"), detail)
        }
    }
}

struct Snapshot: Sendable {
    let results: [Target: ProbeResult]
    let date: Date

    var passingControls: Int {
        Target.controls.filter { $0.confirmsInternet(results[$0]) }.count
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }
}

struct Prober: Sendable {
    private let session: URLSession

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func checkAll(targets: [Target] = Target.allCases) async -> Snapshot {
        let results = await withTaskGroup(of: (Target, ProbeResult).self, returning: [Target: ProbeResult].self) { group in
            for target in targets {
                group.addTask { (target, await check(target)) }
            }
            var results: [Target: ProbeResult] = [:]
            for await (target, result) in group { results[target] = result }
            return results
        }
        return Snapshot(results: results, date: .now)
    }

    func check(_ target: Target) async -> ProbeResult {
        if target == .antigravity { return await checkAntigravity() }
        var request = URLRequest(url: target.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "HEAD"
        let start = ContinuousClock.now
        do {
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { return .failure(.badServerResponse) }
            let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
            return .http(response.statusCode, milliseconds: elapsed)
        } catch let error as URLError {
            return .failure(error.code)
        } catch {
            return .failure(.unknown)
        }
    }

    private enum RegionCheck: Sendable {
        case allowed, blocked, unknown
    }

    private static let notebookLM = URL(string: "https://notebooklm.google.com/")!

    private func checkAntigravity() async -> ProbeResult {
        async let backend = antigravityBackend()
        async let region = antigravityRegion()
        let (backendResult, regionResult) = await (backend, region)
        switch backendResult {
        case let .failure(code):
            return .failure(code)
        case let .http(code, milliseconds):
            return .antigravity(httpCode: code, milliseconds: milliseconds,
                                regionBlocked: regionResult == .blocked, regionChecked: regionResult != .unknown)
        case .antigravity:
            return .failure(.unknown)
        }
    }

    private func antigravityBackend() async -> ProbeResult {
        var request = URLRequest(url: Target.antigravity.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        let start = ContinuousClock.now
        do {
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { return .failure(.badServerResponse) }
            let elapsed = Int((ContinuousClock.now - start) / .milliseconds(1))
            return .http(response.statusCode, milliseconds: elapsed)
        } catch let error as URLError {
            return .failure(error.code)
        } catch {
            return .failure(.unknown)
        }
    }

    private func antigravityRegion() async -> RegionCheck {
        var request = URLRequest(url: Self.notebookLM, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        do {
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { return .unknown }
            let location = response.value(forHTTPHeaderField: "Location") ?? ""
            if location.contains("location=unsupported") { return .blocked }
            return (200..<400).contains(response.statusCode) ? .allowed : .unknown
        } catch {
            return .unknown
        }
    }
}

final class ProbeOptions: @unchecked Sendable {
    private let lock = NSLock()
    private var includeAntigravity = true

    func setIncludeAntigravity(_ include: Bool) {
        lock.lock()
        includeAntigravity = include
        lock.unlock()
    }

    func targets() -> [Target] {
        lock.lock()
        defer { lock.unlock() }
        return includeAntigravity ? Target.allCases : Target.allCases.filter { $0 != .antigravity }
    }
}
