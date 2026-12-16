// Journal partagé : ~/Library/Logs/iMacLink/<Host|Viewer>.log
// Sert au diagnostic (export depuis le menu du Host, qui récupère aussi celui de l'iMac).

import Foundation

final class Log {
    static let shared = Log()

    private let queue = DispatchQueue(label: "imaclink.log", qos: .utility)
    private var handle: FileHandle?
    private(set) var url: URL = FileManager.default.temporaryDirectory.appendingPathComponent("iMacLink.log")
    private let maxBytes: UInt64 = 5 * 1024 * 1024
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    private init() {}

    static var directory: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return lib.appendingPathComponent("Logs/iMacLink", isDirectory: true)
    }

    func setup(role: String) {
        queue.sync {
            let dir = Log.directory
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            url = dir.appendingPathComponent("\(role).log")
            openFile()
            let line = "\n======== \(role) \(Link.appVersion) — \(formatter.string(from: Date())) — \(machineModel()), macOS \(ProcessInfo.processInfo.operatingSystemVersionString) ========\n"
            writeRaw(line)
        }
    }

    func write(_ message: String) {
        let stamp = Date()
        queue.async {
            self.writeRaw("[\(self.formatter.string(from: stamp))] \(message)\n")
        }
    }

    /// Fin du journal (pour l'export de diagnostics).
    func tail(maxBytes n: Int) -> String {
        queue.sync { () -> String in
            handle?.synchronizeFile()
            guard let data = try? Data(contentsOf: url) else { return "(journal vide)" }
            let slice = data.count > n ? data.suffix(n) : data
            return String(decoding: slice, as: UTF8.self)
        }
    }

    private func openFile() {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        handle?.seekToEndOfFile()
    }

    private func writeRaw(_ s: String) {
        guard let h = handle else { return }
        h.write(Data(s.utf8))
        if h.offsetInFile > maxBytes { rotate() }
    }

    private func rotate() {
        handle?.closeFile()
        let old = url.deletingPathExtension().appendingPathExtension("1.log")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
        openFile()
    }
}

/// Raccourci : log("…")
func log(_ message: String) {
    Log.shared.write(message)
}
