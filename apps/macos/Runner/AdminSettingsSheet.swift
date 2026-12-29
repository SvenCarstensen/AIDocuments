import Cocoa
import WebKit

struct AdminSettingsOrigin: Equatable {
  let scheme: String
  let host: String
  let port: Int

  private var defaultPort: Int { scheme == "https" ? 443 : 80 }
  var authorityHost: String { host.contains(":") ? "[\(host)]" : host }
  var address: String { "\(scheme)://\(authorityHost):\(port)" }

  init?(_ url: URL) {
    guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
          let host = url.host.map(Self.normalizedHost), !host.isEmpty,
          url.user == nil, url.password == nil else { return nil }
    let port = url.port ?? (scheme == "https" ? 443 : 80)
    guard (1...65535).contains(port) else { return nil }
    self.scheme = scheme
    self.host = host
    self.port = port
  }

  func contains(_ url: URL?) -> Bool {
    guard let url else { return false }
    return AdminSettingsOrigin(url) == self
  }

  func permitsDownload(_ url: URL?) -> Bool {
    guard let url else { return false }
    if url.scheme?.lowercased() == "blob",
       let source = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path {
      return contains(URL(string: source))
    }
    return contains(url)
  }

  func contains(_ space: URLProtectionSpace) -> Bool {
    return !space.isProxy() && space.`protocol`?.lowercased() == scheme
      && Self.normalizedHost(space.host) == host && space.port == port
  }

  static func normalizedHost(_ host: String) -> String {
    var host = host.lowercased()
    if host.hasPrefix("[") && host.hasSuffix("]") {
      host = String(host.dropFirst().dropLast())
    }
    // Foundation und WebKit können dieselbe IPv6-Adresse unterschiedlich kürzen.
    var address = in6_addr()
    if inet_pton(AF_INET6, host, &address) == 1 {
      var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
      if inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil {
        return String(cString: buffer)
      }
    }
    return host
  }

  func requestRules() throws -> String {
    let base = "^\(scheme)://\(NSRegularExpression.escapedPattern(for: authorityHost))"
    let rule: (String, String) -> [String: [String: String]] = { pattern, action in
      ["trigger": ["url-filter": pattern], "action": ["type": action]]
    }
    // Cookies sind nicht an Ports gebunden. Auch Ressourcen und Weiterleitungen bleiben auf diesem Origin.
    var rules = [
      rule("^https?://", "block"), rule("^wss?://", "block"),
      rule("\(base):\(port)/", "ignore-previous-rules"),
    ]
    if port == defaultPort {
      rules.append(rule("\(base)/", "ignore-previous-rules"))
    }
    return String(decoding: try JSONSerialization.data(withJSONObject: rules), as: UTF8.self)
  }
}

struct AdminSettingsRequest {
  let url: URL
  let origin: AdminSettingsOrigin
  let cookies: [HTTPCookie]
  let title: String
  let closeLabel: String
  let loadError: String
  let language: String?

  init?(arguments: Any?) {
    guard let arguments = arguments as? [String: Any],
          let urlString = arguments["url"] as? String,
          let suppliedURL = URL(string: urlString), let origin = AdminSettingsOrigin(suppliedURL),
          var components = URLComponents(url: suppliedURL, resolvingAgainstBaseURL: false),
          let entries = arguments["cookies"] as? [[String: Any]] else { return nil }
    if origin.host.contains(":") {
      components.host = origin.authorityHost
    }
    guard let url = components.url,
          url.query == nil, url.fragment == nil,
          origin.contains(url) else { return nil }
    let cookies = entries.compactMap { Self.cookie(from: $0, for: url, host: origin.host) }
    guard cookies.count == entries.count else { return nil }

    self.url = url
    self.origin = origin
    self.cookies = cookies
    title = arguments["title"] as? String ?? "Server settings"
    closeLabel = arguments["closeLabel"] as? String ?? "Close"
    loadError = arguments["loadError"] as? String ?? "Could not load the server settings."
    language = arguments["language"] as? String
  }

  private static func cookie(from entry: [String: Any], for url: URL, host: String) -> HTTPCookie? {
    guard let name = entry["name"] as? String,
          name.range(of: #"^[!#$%&'*+.\-^_`|~0-9A-Za-z]+$"#, options: .regularExpression) == name.startIndex..<name.endIndex,
          let value = entry["value"] as? String,
          value.utf8.allSatisfy({ (0x21...0x7e).contains($0) && ![0x22, 0x2c, 0x3b, 0x5c].contains($0) }),
          let path = entry["path"] as? String, path.hasPrefix("/"),
          path.utf8.allSatisfy({ (0x20...0x7e).contains($0) && $0 != 0x3b }),
          let secure = entry["secure"] as? Bool,
          let httpOnly = entry["httpOnly"] as? Bool else { return nil }

    // Ein Set-Cookie ohne Domain ist hostgebunden. Foundation übernimmt auch Secure und HttpOnly.
    var header = "\(name)=\(value); Path=\(path)"
    if secure { header += "; Secure" }
    if httpOnly { header += "; HttpOnly" }
    let cookie = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url).first
    guard let cookie, AdminSettingsOrigin.normalizedHost(cookie.domain) == host,
          cookie.path == path, cookie.value == value,
          cookie.isSecure == secure, cookie.isHTTPOnly == httpOnly else { return nil }
    return cookie
  }
}

@MainActor
final class AdminSettingsSheet: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
  private struct DownloadDestination {
    let source: URL
    let destination: URL
  }

  private weak var parent: NSWindow?
  private let request: AdminSettingsRequest
  private let window: NSWindow
  private let webView: WKWebView
  private let status = NSTextField(wrappingLabelWithString: "")
  private lazy var footer = NSStackView(views: [status])
  private let progress = NSProgressIndicator()
  private let temporaryDirectory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  private var isPresented = false
  private var hasLoadedPage = false
  private var downloads: Set<WKDownload> = []
  private var destinations: [WKDownload: DownloadDestination] = [:]

  init(parent: NSWindow, request: AdminSettingsRequest) {
    self.parent = parent
    self.request = request
    let area = parent.contentLayoutRect
    let height = min(740, max(360, area.height - 70), parent.screen?.visibleFrame.height ?? 740)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: min(1050, area.width), height: height),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    window.title = request.title
    window.isReleasedWhenClosed = false

    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    if let language = request.language,
       let encoded = try? JSONEncoder().encode(language),
       let originJSON = try? JSONEncoder().encode(request.origin.address) {
      let script = """
          if (location.origin === new URL(\(String(decoding: originJSON, as: UTF8.self))).origin) {
            try {
              if (!localStorage.getItem('language')) {
                localStorage.setItem('language', \(String(decoding: encoded, as: UTF8.self)));
              }
            } catch (_) {}
          }
          """
      configuration.userContentController.addUserScript(
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
      )
    }
    webView = WKWebView(frame: .zero, configuration: configuration)
    super.init()
    webView.navigationDelegate = self
    webView.uiDelegate = self
    buildView()
  }

  func present(onClose: @escaping () -> Void) {
    guard let parent else {
      onClose()
      return
    }
    isPresented = true
    progress.startAnimation(nil)
    parent.beginSheet(window) { [weak self] _ in
      self?.tearDown()
      onClose()
    }
    Task { await load() }
  }

  private func buildView() {
    let title = NSTextField(labelWithString: request.title)
    title.font = .systemFont(ofSize: 15, weight: .semibold)
    let close = NSButton(title: request.closeLabel, target: self, action: #selector(closeSheet))
    progress.style = .spinning
    progress.controlSize = .small
    progress.isDisplayedWhenStopped = false
    let header = NSStackView(views: [title, NSView(), progress, close])
    header.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

    status.textColor = .secondaryLabelColor
    footer.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
    footer.isHidden = true
    let content = NSStackView(views: [header, webView, footer])
    content.orientation = .vertical
    content.alignment = .leading
    content.spacing = 0
    for view in content.arrangedSubviews {
      view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
    }
    window.contentView = content
  }

  private func load() async {
    guard isPresented else { return }
    do {
      try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false)
      guard let store = WKContentRuleListStore(url: temporaryDirectory),
            let rules = try await store.compileContentRuleList(
        forIdentifier: "AdminSettings", encodedContentRuleList: request.origin.requestRules()
      ) else {
        showError()
        return
      }
      guard isPresented else {
        try? FileManager.default.removeItem(at: temporaryDirectory)
        return
      }
      webView.configuration.userContentController.add(rules)
    } catch {
      showError()
      return
    }
    for cookie in request.cookies {
      guard isPresented else { return }
      await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
    }
    guard isPresented else { return }
    webView.load(URLRequest(url: request.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
  }

  @objc private func closeSheet() {
    parent?.endSheet(window)
  }

  private func tearDown() {
    isPresented = false
    webView.stopLoading()
    webView.navigationDelegate = nil
    webView.uiDelegate = nil
    let directory = temporaryDirectory
    let cancellations = DispatchGroup()
    for download in downloads {
      download.delegate = nil
      cancellations.enter()
      download.cancel { _ in cancellations.leave() }
    }
    downloads.removeAll()
    destinations.removeAll()
    cancellations.notify(queue: .main) { try? FileManager.default.removeItem(at: directory) }
  }

  private func showError(_ message: String? = nil) {
    guard isPresented else { return }
    progress.stopAnimation(nil)
    status.stringValue = message ?? request.loadError
    footer.isHidden = false
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if isPresented, action.shouldPerformDownload, request.origin.permitsDownload(action.request.url) {
      decisionHandler(.download)
      return
    }
    guard isPresented, request.origin.contains(action.request.url) else {
      decisionHandler(.cancel)
      if !hasLoadedPage { showError() }
      return
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    guard isPresented, request.origin.contains(response.response.url),
          let http = response.response as? HTTPURLResponse, http.statusCode < 400 else {
      decisionHandler(.cancel)
      if response.isForMainFrame { showError() }
      return
    }
    let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased()
    let shouldDownload = !response.canShowMIMEType || disposition?.hasPrefix("attachment") == true
    decisionHandler(shouldDownload ? .download : .allow)
  }

  func webView(
    _ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    respond(to: challenge, completionHandler: completionHandler)
  }

  private func respond(
    to challenge: URLAuthenticationChallenge,
    completionHandler: (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    let space = challenge.protectionSpace
    let shouldValidate = isPresented && request.origin.contains(space)
      && space.authenticationMethod == NSURLAuthenticationMethodServerTrust
    completionHandler(shouldValidate ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    footer.isHidden = true
    progress.startAnimation(nil)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    hasLoadedPage = true
    progress.stopAnimation(nil)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    let error = error as NSError
    if (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
      || (hasLoadedPage && error.domain == "WebKitErrorDomain" && error.code == 102) {
      progress.stopAnimation(nil)
    } else {
      showError()
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    showError()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    showError()
  }

  func webView(
    _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
    for action: WKNavigationAction, windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if isPresented, action.targetFrame == nil, request.origin.contains(action.request.url) {
      webView.load(action.request)
    }
    return nil
  }

  func webView(
    _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void
  ) {
    guard canPresentDialog(from: frame) else {
      completionHandler(nil)
      return
    }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = parameters.allowsMultipleSelection
    panel.canChooseDirectories = parameters.allowsDirectories
    panel.beginSheetModal(for: window) { response in
      completionHandler(response == .OK ? panel.urls : nil)
    }
  }

  private func canPresentDialog(from frame: WKFrameInfo) -> Bool {
    return isPresented && window.attachedSheet == nil && request.origin.contains(frame.request.url)
  }

  private func alert(_ message: String) -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .informational
    alert.messageText = request.title
    alert.informativeText = message
    alert.addButton(withTitle: NSLocalizedString("OK", comment: "Confirm JavaScript dialog"))
    return alert
  }

  func webView(
    _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void
  ) {
    guard canPresentDialog(from: frame) else {
      completionHandler()
      return
    }
    alert(message).beginSheetModal(for: window) { _ in completionHandler() }
  }

  func webView(
    _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void
  ) {
    guard canPresentDialog(from: frame) else {
      completionHandler(false)
      return
    }
    let dialog = alert(message)
    dialog.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel JavaScript dialog"))
    dialog.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
  }

  func webView(
    _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
    initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void
  ) {
    guard canPresentDialog(from: frame) else {
      completionHandler(nil)
      return
    }
    let dialog = alert(prompt)
    dialog.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel JavaScript dialog"))
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
    field.stringValue = defaultText ?? ""
    dialog.accessoryView = field
    dialog.window.initialFirstResponder = field
    dialog.beginSheetModal(for: window) { response in
      completionHandler(response == .alertFirstButtonReturn ? field.stringValue : nil)
    }
  }

  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
    begin(download)
  }

  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
    begin(download)
  }

  private func begin(_ download: WKDownload) {
    guard isPresented else {
      download.cancel(nil)
      return
    }
    downloads.insert(download)
    download.delegate = self
    progress.stopAnimation(nil)
  }

  func download(
    _ download: WKDownload, willPerformHTTPRedirection response: HTTPURLResponse, newRequest: URLRequest,
    decisionHandler: @escaping (WKDownload.RedirectPolicy) -> Void
  ) {
    let allow = isPresented && request.origin.contains(newRequest.url)
    decisionHandler(allow ? .allow : .cancel)
    if !allow { showError() }
  }

  func download(
    _ download: WKDownload, didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    respond(to: challenge, completionHandler: completionHandler)
  }

  func download(
    _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
    completionHandler: @escaping (URL?) -> Void
  ) {
    guard isPresented, window.attachedSheet == nil, request.origin.permitsDownload(response.url) else {
      downloads.remove(download)
      completionHandler(nil)
      return
    }
    let panel = NSSavePanel()
    let name = (suggestedFilename as NSString).lastPathComponent
    panel.nameFieldStringValue = ["", ".", ".."].contains(name) ? "Download" : name
    panel.beginSheetModal(for: window) { [weak self] response in
      guard let self, self.isPresented, response == .OK, let destination = panel.url else {
        self?.downloads.remove(download)
        completionHandler(nil)
        return
      }
      let source = self.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      self.destinations[download] = DownloadDestination(source: source, destination: destination)
      completionHandler(source)
    }
  }

  func downloadDidFinish(_ download: WKDownload) {
    downloads.remove(download)
    guard let file = destinations.removeValue(forKey: download), isPresented else { return }
    let files = FileManager.default
    let accessed = file.destination.startAccessingSecurityScopedResource()
    defer {
      if accessed { file.destination.stopAccessingSecurityScopedResource() }
      try? files.removeItem(at: file.source)
    }
    do {
      if files.fileExists(atPath: file.destination.path) {
        _ = try files.replaceItemAt(file.destination, withItemAt: file.source)
      } else {
        try files.moveItem(at: file.source, to: file.destination)
      }
    } catch {
      showError(NSLocalizedString("Could not save the download.", comment: "Failed to save a server download"))
    }
  }

  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    guard downloads.remove(download) != nil else { return }
    if let file = destinations.removeValue(forKey: download) {
      try? FileManager.default.removeItem(at: file.source)
    }
    showError()
  }
}
