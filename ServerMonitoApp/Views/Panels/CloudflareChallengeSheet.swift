import SwiftUI
import WebKit

public struct CloudflareClearanceResult {
    public let cookies: [HTTPCookie]
    public let cookieHeader: String
    public let userAgent: String?

    public init(cookies: [HTTPCookie], cookieHeader: String, userAgent: String?) {
        self.cookies = cookies
        self.cookieHeader = cookieHeader
        self.userAgent = userAgent
    }
}

public enum CloudflareCookieHelper {
    public static func cookieMatchesHost(_ cookie: HTTPCookie, host: String) -> Bool {
        let targetHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !targetHost.isEmpty else { return false }
        let rawDomain = cookie.domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rawDomain.isEmpty else { return false }
        if rawDomain.hasPrefix(".") {
            let bare = String(rawDomain.dropFirst())
            return targetHost == bare || targetHost.hasSuffix(rawDomain)
        }
        return targetHost == rawDomain || targetHost.hasSuffix(".\(rawDomain)")
    }

    public static func cookieMatchesAnyHost(_ cookie: HTTPCookie, hosts: [String]) -> Bool {
        hosts.contains { cookieMatchesHost(cookie, host: $0) }
    }

    public static func selectClearanceCookies(from hostMatchingCookies: [HTTPCookie]) -> [HTTPCookie] {
        guard hasCloudflareClearanceCookie(in: hostMatchingCookies) else {
            return hostMatchingCookies
        }
        let cfOnly = hostMatchingCookies.filter { PanelCookieJarRegistry.isCloudflareCookieName($0.name) }
        return cfOnly.isEmpty ? hostMatchingCookies : cfOnly
    }

    public static func formatCookieHeader(from cookies: [HTTPCookie]) -> String {
        var deduped: [String: String] = [:]
        for cookie in cookies where !cookie.name.isEmpty {
            deduped[cookie.name] = cookie.value
        }
        return deduped
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }

    public static func hasCloudflareClearanceCookie(in cookies: [HTTPCookie]) -> Bool {
        cookies.contains { $0.name.lowercased() == "cf_clearance" && !$0.value.isEmpty }
    }
}

struct CloudflareChallengeSheet: View {
    let panelName: String
    let targetURL: URL
    let allowInsecureTLS: Bool
    let onComplete: (CloudflareClearanceResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var statusText = "正在加载验证页面，请点击下方 Cloudflare 盾牌完成验证..."
    @State private var reloadTrigger = 0
    @State private var manualExtractTrigger = 0
    @State private var didComplete = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))

                Divider()

                CloudflareChallengeWebView(
                    targetURL: targetURL,
                    allowInsecureTLS: allowInsecureTLS,
                    reloadTrigger: reloadTrigger,
                    manualExtractTrigger: manualExtractTrigger,
                    onLoadingChange: { loading in
                        isLoading = loading
                    },
                    onStatusChange: { text in
                        statusText = text
                    },
                    onCleared: { result in
                        guard !didComplete else { return }
                        didComplete = true
                        onComplete(result)
                        dismiss()
                    }
                )
                .ignoresSafeArea(edges: .bottom)
            }
            .navigationTitle("\(panelName) · 过盾验证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        reloadTrigger += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    Button("已完成") {
                        manualExtractTrigger += 1
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct CloudflareChallengeWebView: UIViewRepresentable {
    let targetURL: URL
    let allowInsecureTLS: Bool
    let reloadTrigger: Int
    let manualExtractTrigger: Int
    let onLoadingChange: (Bool) -> Void
    let onStatusChange: (String) -> Void
    let onCleared: (CloudflareClearanceResult) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        // Include Mobile Safari tokens so Cloudflare Turnstile does not reject embedded WKWebView
        config.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.attach(webView: webView)

        var req = URLRequest(url: targetURL)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(req)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReloadTrigger != reloadTrigger {
            context.coordinator.lastReloadTrigger = reloadTrigger
            var req = URLRequest(url: targetURL)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            webView.load(req)
        }
        if context.coordinator.lastManualExtractTrigger != manualExtractTrigger {
            context.coordinator.lastManualExtractTrigger = manualExtractTrigger
            context.coordinator.extractAndComplete(from: webView, force: true)
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: CloudflareChallengeWebView
        var lastReloadTrigger: Int = 0
        var lastManualExtractTrigger: Int = 0
        private weak var webView: WKWebView?
        private var pollTimer: Timer?
        private var didEmitResult = false

        init(parent: CloudflareChallengeWebView) {
            self.parent = parent
            self.lastReloadTrigger = parent.reloadTrigger
            self.lastManualExtractTrigger = parent.manualExtractTrigger
        }

        deinit {
            stopPolling()
        }

        func attach(webView: WKWebView) {
            self.webView = webView
            stopPolling()
            pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
                guard let self, let wv = self.webView, !self.didEmitResult else { return }
                self.extractAndComplete(from: wv, force: false)
            }
        }

        func stopPolling() {
            pollTimer?.invalidate()
            pollTimer = nil
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            if parent.allowInsecureTLS,
               challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.onLoadingChange(true)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.parent.onLoadingChange(false)
            }
            extractAndComplete(from: webView, force: false)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handleNavigationError(error)
        }

        private func handleNavigationError(_ error: Error) {
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                return
            }
            DispatchQueue.main.async {
                self.parent.onLoadingChange(false)
                self.parent.onStatusChange("页面加载出错：\(error.localizedDescription)，可点击右上角刷新重试")
            }
        }

        func extractAndComplete(from webView: WKWebView, force: Bool) {
            guard !didEmitResult else { return }
            var candidateHosts: [String] = []
            if let initialHost = parent.targetURL.host, !initialHost.isEmpty {
                candidateHosts.append(initialHost)
            }
            if let currentHost = webView.url?.host, !currentHost.isEmpty,
               !candidateHosts.contains(where: { $0.caseInsensitiveCompare(currentHost) == .orderedSame }) {
                candidateHosts.append(currentHost)
            }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] allCookies in
                guard let self, !self.didEmitResult else { return }
                let matching = allCookies.filter { CloudflareCookieHelper.cookieMatchesAnyHost($0, hosts: candidateHosts) }
                let hasClearance = CloudflareCookieHelper.hasCloudflareClearanceCookie(in: matching)

                if !force && !hasClearance {
                    return
                }

                let selectedCookies = CloudflareCookieHelper.selectClearanceCookies(from: matching)

                let checkScript = """
                (function() {
                    var title = (document.title || '').toLowerCase();
                    var isChallenge = title.indexOf('just a moment') !== -1
                        || title.indexOf('attention required') !== -1
                        || !!document.querySelector('#challenge-running, #turnstile-wrapper, iframe[src*="challenges.cloudflare.com"]');
                    return {
                        ua: navigator.userAgent || '',
                        isChallenge: isChallenge
                    };
                })();
                """

                webView.evaluateJavaScript(checkScript) { [weak self] value, _ in
                    guard let self, !self.didEmitResult else { return }
                    let info = value as? [String: Any]
                    let isChallenge = (info?["isChallenge"] as? Bool) ?? false
                    let ua = info?["ua"] as? String

                    if !force && isChallenge {
                        DispatchQueue.main.async {
                            self.parent.onStatusChange("请点击页面中的 Cloudflare 验证框，通过后将自动返回...")
                        }
                        return
                    }

                    let cookieHeader = CloudflareCookieHelper.formatCookieHeader(from: selectedCookies)
                    if force && cookieHeader.isEmpty {
                        DispatchQueue.main.async {
                            self.parent.onStatusChange("暂未获取到站点 Cookie，请先等待页面加载或点击盾牌验证")
                        }
                        return
                    }

                    self.didEmitResult = true
                    self.stopPolling()
                    let result = CloudflareClearanceResult(
                        cookies: selectedCookies,
                        cookieHeader: cookieHeader,
                        userAgent: ua
                    )
                    DispatchQueue.main.async {
                        self.parent.onStatusChange("验证已通过，正在保存凭证...")
                        self.parent.onCleared(result)
                    }
                }
            }
        }
    }
}
