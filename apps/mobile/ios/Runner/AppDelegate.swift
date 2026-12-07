import Flutter
import UIKit
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LedgerlyPortal") {
      registrar.register(PortalFactory(messenger: registrar.messenger()), withId: "ledgerly/portal")
    }
  }
}

private final class PortalFactory: NSObject, FlutterPlatformViewFactory {
  let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withFrame frame: CGRect, viewIdentifier id: Int64, arguments args: Any?) -> FlutterPlatformView {
    let address = (args as? [String: String])?["url"] ?? ""
    return PortalView(frame: frame, id: id, address: address, messenger: messenger)
  }
}

private final class PortalView: NSObject, FlutterPlatformView, WKNavigationDelegate {
  let webView: WKWebView
  let channel: FlutterMethodChannel
  let portal: URL?
  private var downloads: [ObjectIdentifier: AnyObject] = [:]

  init(frame: CGRect, id: Int64, address: String, messenger: FlutterBinaryMessenger) {
    portal = URL(string: address)
    webView = WKWebView(frame: frame)
    channel = FlutterMethodChannel(name: "ledgerly/portal/\(id)", binaryMessenger: messenger)
    super.init()
    webView.navigationDelegate = self
    webView.allowsBackForwardNavigationGestures = true
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "back" else { result(FlutterMethodNotImplemented); return }
      guard let self, self.webView.canGoBack else { result(false); return }
      self.webView.goBack()
      result(true)
    }
    if let portal, portal.scheme == "https", portal.host != nil, portal.user == nil {
      webView.load(URLRequest(url: portal))
    }
  }

  deinit {
    channel.setMethodCallHandler(nil)
  }

  func view() -> UIView { webView }

  func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    guard let url = action.request.url else { decisionHandler(.cancel); return }
    if #available(iOS 14.5, *), action.shouldPerformDownload, url.scheme == "blob" {
      decisionHandler(.download)
      return
    }
    if url.scheme == "https", url.host == portal?.host, (url.port ?? 443) == (portal?.port ?? 443) {
      decisionHandler(.allow)
    } else {
      decisionHandler(.cancel)
      let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
      let signedDownload = url.path.hasPrefix("/storage/v1/object/sign/compliance-evidence/")
        && parameters?.contains(where: { $0.name == "token" }) == true
        && parameters?.contains(where: { $0.name == "download" }) == true
      if url.scheme == "https", action.navigationType == .linkActivated || signedDownload {
        UIApplication.shared.open(url)
      }
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
               decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
    if #available(iOS 14.5, *), disposition.lowercased().contains("attachment") {
      decisionHandler(.download)
    } else {
      decisionHandler(.allow)
    }
  }

  @available(iOS 14.5, *)
  func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
    handle(download)
  }

  @available(iOS 14.5, *)
  func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
    handle(download)
  }

  @available(iOS 14.5, *)
  private func handle(_ download: WKDownload) {
    let key = ObjectIdentifier(download)
    let handler = PortalDownload { [weak self] url in
      guard let self else { return }
      self.downloads.removeValue(forKey: key)
      guard let url, var presenter = self.webView.window?.rootViewController else { return }
      while let next = presenter.presentedViewController { presenter = next }
      let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      share.popoverPresentationController?.sourceView = self.webView
      share.popoverPresentationController?.sourceRect = self.webView.bounds
      share.completionWithItemsHandler = { _, _, _, _ in
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
      }
      presenter.present(share, animated: true)
    }
    downloads[key] = handler
    download.delegate = handler
  }
}

@available(iOS 14.5, *)
private final class PortalDownload: NSObject, WKDownloadDelegate {
  let finished: (URL?) -> Void
  private var location: URL?

  init(finished: @escaping (URL?) -> Void) {
    self.finished = finished
  }

  @available(iOS 14.5, *)
  func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                completionHandler: @escaping (URL?) -> Void) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
      let file = (suggestedFilename as NSString).lastPathComponent
      location = directory.appendingPathComponent(file.isEmpty || file == "." || file == ".." ? "ledgerly-export" : file)
    } catch {
      location = nil
    }
    completionHandler(location)
  }

  @available(iOS 14.5, *)
  func downloadDidFinish(_ download: WKDownload) { finished(location) }

  @available(iOS 14.5, *)
  func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
    if let location { try? FileManager.default.removeItem(at: location.deletingLastPathComponent()) }
    finished(nil)
  }
}
