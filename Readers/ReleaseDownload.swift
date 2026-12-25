import CryptoKit
import Foundation

/// Downloads one already-selected GitHub asset. Provider requests use the
/// separate, nonredirecting ReaderHTTP session and never enter this path.
enum ReleaseDownload {
    enum Failure: LocalizedError {
        case invalidAsset, response, size, digest

        var errorDescription: String? {
            switch self {
            case .invalidAsset: "更新包信息无效，请重新检查更新。"
            case .response: "更新包下载地址或响应无效。"
            case .size: "更新包大小与发布信息不一致。"
            case .digest: "更新包 SHA-256 校验失败。"
            }
        }
    }

    // The public download URL normally redirects once to the signed CDN URL.
    // Reject a second hop, credentials, nonstandard ports and look-alike hosts.
    static func isReleaseCDN(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "release-assets.githubusercontent.com" &&
            url.user == nil && url.password == nil && url.port == nil && url.fragment == nil &&
            url.path.hasPrefix("/github-production-release-asset/")
    }

    private final class Redirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard response.url == task.originalRequest?.url, response.statusCode == 302,
                  let url = request.url, isReleaseCDN(url) else { completionHandler(nil); return }
            completionHandler(request)
        }
    }

    static func fetch(_ asset: ReleaseProbe.Asset, to file: URL,
                      progress: @escaping @Sendable (Int) -> Void) async throws {
        try await fetch(asset, to: file, progress: progress, configuration: .ephemeral)
    }

    static func fetch(_ asset: ReleaseProbe.Asset, to file: URL, progress: @escaping @Sendable (Int) -> Void,
                      configuration: URLSessionConfiguration) async throws {
        try Task.checkCancellation()
        guard asset.isValid, file.isFileURL else { throw Failure.invalidAsset }
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 600
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: Redirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: asset.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        request.setValue("Orbit", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        progress(0)
        do {
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let url = http.url, url == asset.url || isReleaseCDN(url) else { throw Failure.response }
                guard http.expectedContentLength == NSURLSessionTransferSizeUnknown ||
                      http.expectedContentLength == asset.size else { throw Failure.size }
                try await write(bytes, asset: asset, to: file, progress: progress)
            } onCancel: {
                session.invalidateAndCancel()
            }
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    private static func write(_ bytes: URLSession.AsyncBytes, asset: ReleaseProbe.Asset, to file: URL,
                              progress: @Sendable (Int) -> Void) async throws {
        let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var verified = false
        defer {
            if !verified {
                try? handle.close()
                unlink(file.path)
            }
        }
        var digest = SHA256()
        var chunk = Data()
        var count = 0, lastProgress = 0
        for try await byte in bytes {
            guard count < asset.size else { throw Failure.size }
            count += 1
            chunk.append(byte)
            if chunk.count == 64 * 1024 || count == asset.size {
                try Task.checkCancellation()
                digest.update(data: chunk)
                try handle.write(contentsOf: chunk)
                chunk.removeAll(keepingCapacity: true)
                let percent = min(99, count * 100 / asset.size)
                if percent > lastProgress {
                    progress(percent)
                    lastProgress = percent
                }
            }
        }
        try Task.checkCancellation()
        guard count == asset.size else { throw Failure.size }
        let result = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard result == asset.sha256 else { throw Failure.digest }
        try handle.close()
        verified = true
        progress(100)
    }
}
