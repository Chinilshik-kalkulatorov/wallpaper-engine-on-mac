import AgentCore
import Foundation
import WebKit

/// Serves the files of one item folder to its web view under the item's own origin, and behind
/// it, for a request under `files/` that the item folder does not have, the `files` folder of a
/// preset (capability `preset-files`).
///
/// Every request goes through `WebPathResolver`, so nothing outside the two folders can be read.
/// Files are streamed in pieces and byte ranges are answered, which media elements need to seek.
@MainActor
final class ItemSchemeHandler: NSObject, WKURLSchemeHandler {
    private let root: URL
    /// The second, read-only root; nil for a wallpaper without one.
    private let preset: WebPresetFiles?
    /// Round 3 of 1.0.0: the files and folders the owner chose, served under `~user/`; nil: none.
    private let userFiles: WebUserFiles?
    private let identity: WebItemIdentity
    /// Sent as `Content-Security-Policy` with every answer while the network is off.
    private let securityPolicy: String?
    private let queue = DispatchQueue(label: "driftglass.web.files", qos: .userInitiated)

    /// One request whose file is still being sent.
    private struct Transfer {
        let task: any WKURLSchemeTask
        let descriptor: Int32
        var offset: Int64
        var remaining: Int64
        /// Set when WebKit withdrew the request. The task must not be touched afterwards.
        var stopped = false
    }

    private var transfers: [ObjectIdentifier: Transfer] = [:]
    private(set) var answered = 0
    private(set) var refused = 0
    /// Of `answered`: files that came from the preset's root.
    private(set) var answeredFromPreset = 0
    /// Of `answered`: files the owner chose (`~user/`).
    private(set) var answeredFromUser = 0
    /// Requests whose path lies under `files/`, and those of them that got no file.
    private(set) var underFiles = 0
    private(set) var underFilesUnanswered = 0

    /// The counts for the status (`renderer.web.files`).
    var counts: WebStatus.Files {
        var files = WebStatus.Files(answered: answered, unanswered: refused, underFiles: underFiles, underFilesUnanswered: underFilesUnanswered,
                                    presetRoot: preset != nil, fromPreset: answeredFromPreset)
        if let userFiles {
            files.userFiles = userFiles.files.count
            files.userFolders = userFiles.folders.count
            files.fromUser = answeredFromUser
        }
        return files
    }

    static let pieceBytes = 512 * 1024

    init(root: URL, identity: WebItemIdentity, securityPolicy: String?, preset: WebPresetFiles? = nil, userFiles: WebUserFiles? = nil) {
        self.preset = preset
        self.userFiles = userFiles
        self.root = root
        self.identity = identity
        self.securityPolicy = securityPolicy
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let method = (task.request.httpMethod ?? "GET").uppercased()
        let filesRequest = URLComponents(url: url, resolvingAgainstBaseURL: false).map {
            WebPathResolver.isUnderFiles(encodedPath: $0.percentEncodedPath)
        } ?? false
        if filesRequest { underFiles += 1 }
        guard method == "GET" || method == "HEAD" else {
            refused += 1
            if filesRequest { underFilesUnanswered += 1 }
            respond(task, url: url, status: 405, headers: ["Allow": "GET, HEAD"], text: "the files of a wallpaper can only be read")
            return
        }
        let file: URL
        let fromPreset: Bool
        let fromUser: Bool
        switch WebPathResolver.resolve(url: url, identity: identity, root: root, preset: preset, userFiles: userFiles) {
        case .success(let resolved): (file, fromPreset, fromUser) = (resolved.file, resolved.fromPreset, resolved.fromUser)
        case .failure(let error):
            refused += 1
            if filesRequest { underFilesUnanswered += 1 }
            respond(task, url: url, status: error.status, headers: [:], text: error.reason)
            return
        }
        // The resolver returned the real path; O_NOFOLLOW refuses a link put there since.
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        var info = stat()
        guard descriptor >= 0, fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            if descriptor >= 0 { close(descriptor) }
            refused += 1
            if filesRequest { underFilesUnanswered += 1 }
            respond(task, url: url, status: 404, headers: [:], text: "not found")
            return
        }
        let size = Int64(info.st_size)
        var headers = ["Content-Type": WebContentType.forFile(named: file.lastPathComponent),
                       "Accept-Ranges": "bytes", "Cache-Control": "no-cache"]
        let offset: Int64
        let length: Int64
        let status: Int
        switch WebRange.parse(header: task.request.value(forHTTPHeaderField: "Range"), size: size) {
        case .whole:
            (offset, length, status) = (0, size, 200)
        case .partial(let start, let count):
            (offset, length, status) = (start, count, 206)
            headers["Content-Range"] = "bytes \(start)-\(start + count - 1)/\(size)"
        case .unsatisfiable:
            close(descriptor)
            // Counted like every request that gets no file (review of increment 11: it was
            // counted under `files/` only, so `underFilesUnanswered` could pass `unanswered`).
            refused += 1
            if filesRequest { underFilesUnanswered += 1 }
            respond(task, url: url, status: 416, headers: ["Content-Range": "bytes */\(size)"], text: "the range lies behind the end of the file")
            return
        }
        headers["Content-Length"] = String(length)
        if let securityPolicy { headers["Content-Security-Policy"] = securityPolicy }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers) else {
            close(descriptor)
            task.didFailWithError(URLError(.cannotParseResponse))
            return
        }
        answered += 1
        if fromPreset { answeredFromPreset += 1 }
        if fromUser { answeredFromUser += 1 }
        task.didReceive(response)
        guard method == "GET", length > 0 else {
            close(descriptor)
            task.didFinish()
            return
        }
        let key = ObjectIdentifier(task)
        transfers[key] = Transfer(task: task, descriptor: descriptor, offset: offset, remaining: length)
        readNextPiece(key)
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        // The descriptor is closed when the read that is under way comes back, not here: a read on
        // a closed (and perhaps reused) descriptor must not happen.
        transfers[ObjectIdentifier(task)]?.stopped = true
    }

    /// Withdraws every transfer, for teardown.
    func stopAll() {
        for key in transfers.keys { transfers[key]?.stopped = true }
    }

    private func readNextPiece(_ key: ObjectIdentifier) {
        guard let transfer = transfers[key] else { return }
        let descriptor = transfer.descriptor
        let offset = transfer.offset
        let count = Int(min(transfer.remaining, Int64(Self.pieceBytes)))
        queue.async { [weak self] in
            var piece = Data(count: count)
            let got = piece.withUnsafeMutableBytes { buffer -> Int in
                guard let base = buffer.baseAddress else { return -1 }
                return pread(descriptor, base, count, offset)
            }
            if got >= 0, got < count { piece.removeSubrange(got..<count) }
            let result: Data? = got > 0 ? piece : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let self {
                        self.deliver(key, piece: result)
                    } else {
                        close(descriptor)
                    }
                }
            }
        }
    }

    private func deliver(_ key: ObjectIdentifier, piece: Data?) {
        guard var transfer = transfers[key] else { return }
        if transfer.stopped {
            close(transfer.descriptor)
            transfers[key] = nil
            return
        }
        guard let piece else {
            // The file ended early or could not be read: the answer cannot be completed.
            close(transfer.descriptor)
            transfers[key] = nil
            transfer.task.didFailWithError(URLError(.cannotLoadFromNetwork))
            return
        }
        transfer.task.didReceive(piece)
        transfer.offset += Int64(piece.count)
        transfer.remaining -= Int64(piece.count)
        if transfer.remaining <= 0 {
            close(transfer.descriptor)
            transfers[key] = nil
            transfer.task.didFinish()
            return
        }
        transfers[key] = transfer
        readNextPiece(key)
    }

    private func respond(_ task: any WKURLSchemeTask, url: URL, status: Int, headers: [String: String], text: String) {
        var fields = headers
        let body = Data(text.utf8)
        fields["Content-Type"] = "text/plain; charset=utf-8"
        fields["Content-Length"] = String(body.count)
        if let securityPolicy { fields["Content-Security-Policy"] = securityPolicy }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields) else {
            task.didFailWithError(URLError(.cannotParseResponse))
            return
        }
        task.didReceive(response)
        if (task.request.httpMethod ?? "GET").uppercased() != "HEAD" { task.didReceive(body) }
        task.didFinish()
    }
}
