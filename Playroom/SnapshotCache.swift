import SwiftUI
import WebKit
import CryptoKit

/// Renders component HTML+CSS into static UIImage thumbnails via a single offscreen WKWebView queue.
/// Sidebar thumbnails display these static images — never live web views.
@MainActor
final class SnapshotCache: NSObject, WKNavigationDelegate {
    static let shared = SnapshotCache()

    private let memCache = NSCache<NSString, UIImage>()
    private let diskDir: URL
    let webView: WKWebView

    private struct Job {
        let key: String
        let html: String
        let width: CGFloat
        let height: CGFloat
        let completion: (UIImage?) -> Void
    }

    private var queue: [Job] = []
    private var inFlight: [String: [(UIImage?) -> Void]] = [:]
    private var currentJob: Job? = nil

    private override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        self.diskDir = caches.appendingPathComponent("playroom-snapshots-v1", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)

        let cfg = WKWebViewConfiguration()
        cfg.suppressesIncrementalRendering = true
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.scrollView.isScrollEnabled = false
        wv.isUserInteractionEnabled = false
        self.webView = wv

        super.init()
        self.webView.navigationDelegate = self
        self.memCache.countLimit = 250
    }

    func cacheKey(for item: ComponentItem) -> String {
        let raw = "\(Int(item.w))x\(Int(item.h))|\(item.css)|\(item.html)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func cachedImage(for item: ComponentItem) -> UIImage? {
        let key = cacheKey(for: item)
        if let img = memCache.object(forKey: key as NSString) { return img }
        let file = diskDir.appendingPathComponent("\(key).png")
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) {
            memCache.setObject(img, forKey: key as NSString)
            return img
        }
        return nil
    }

    func render(item: ComponentItem, completion: @escaping (UIImage?) -> Void) {
        if let existing = cachedImage(for: item) {
            completion(existing)
            return
        }
        let key = cacheKey(for: item)
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            return
        }
        inFlight[key] = [completion]
        let clampedW = min(max(item.w, 60), 640)
        let clampedH = min(max(item.h, 40), 480)
        queue.append(Job(key: key, html: item.renderedDocument(), width: clampedW, height: clampedH, completion: { _ in }))
        drainIfIdle()
    }

    private func drainIfIdle() {
        guard currentJob == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        currentJob = job
        webView.frame = CGRect(x: 0, y: 0, width: job.width, height: job.height)
        webView.loadHTMLString(job.html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let job = currentJob else { return }
        // Brief settle for CSS layout before taking snapshot
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard self.currentJob?.key == job.key else { return }
            let config = WKSnapshotConfiguration()
            config.rect = CGRect(x: 0, y: 0, width: job.width, height: job.height)
            config.snapshotWidth = NSNumber(value: Double(min(job.width, 320)))
            config.afterScreenUpdates = true
            let image: UIImage?
            do {
                image = try await webView.takeSnapshot(configuration: config)
            } catch {
                image = nil
            }
            if let img = image {
                self.memCache.setObject(img, forKey: job.key as NSString)
                if let png = img.pngData() {
                    try? png.write(to: self.diskDir.appendingPathComponent("\(job.key).png"), options: .atomic)
                }
            }
            let callbacks = self.inFlight.removeValue(forKey: job.key) ?? []
            self.currentJob = nil
            for cb in callbacks { cb(image) }
            self.drainIfIdle()
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishCurrentWithNil()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishCurrentWithNil()
    }

    private func finishCurrentWithNil() {
        guard let job = currentJob else { return }
        let callbacks = inFlight.removeValue(forKey: job.key) ?? []
        currentJob = nil
        for cb in callbacks { cb(nil) }
        drainIfIdle()
    }
}

/// Invisible 1×1 host attached to the root view hierarchy so WebKit always composites offscreen snapshots.
struct SnapshotRendererHost: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        host.clipsToBounds = true
        host.isUserInteractionEnabled = false
        let wv = SnapshotCache.shared.webView
        if wv.superview !== host {
            wv.removeFromSuperview()
            host.addSubview(wv)
        }
        return host
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Static rendered thumbnail for a component in the sidebar (never a live WKWebView).
struct ComponentThumbnailView: View {
    let item: ComponentItem
    @State private var image: UIImage? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.quaternary.opacity(0.6))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(6)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
            }
        }
        .frame(height: 88)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.separator.opacity(0.4), lineWidth: 0.5)
        )
        .task(id: SnapshotCache.shared.cacheKey(for: item)) {
            if let cached = SnapshotCache.shared.cachedImage(for: item) {
                image = cached
            } else {
                SnapshotCache.shared.render(item: item) { img in
                    image = img
                }
            }
        }
    }
}
