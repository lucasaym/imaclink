// Export de diagnostics :
// un zip avec le journal du Mac, celui de l'iMac (récupéré par le câble) et un résumé.

import AppKit

enum Diagnostics {
    static func export(summary: String, viewerLog: String?) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "iMacLink Diagnostics \(f.string(from: Date()))"

        let work = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: work)
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try summary.write(to: work.appendingPathComponent("diagnostics.txt"), atomically: true, encoding: .utf8)
            try Log.shared.tail(maxBytes: 4 * 1024 * 1024)
                .write(to: work.appendingPathComponent("Host.log"), atomically: true, encoding: .utf8)
            let viewer = viewerLog ?? "(no answer from the iMac: no Viewer connected)\n"
            try viewer.write(to: work.appendingPathComponent("Viewer.log"), atomically: true, encoding: .utf8)
        } catch {
            alert(L("Export failed"), error.localizedDescription)
            return
        }

        // Bureau d'abord ; s'il est refusé (confidentialité), dossier des journaux.
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        var targets: [URL] = []
        if let d = desktop { targets.append(d) }
        targets.append(Log.directory)
        for dir in targets {
            let zip = dir.appendingPathComponent(name + ".zip")
            let (code, out) = PowerManager.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", work.path, zip.path])
            if code == 0 {
                log("diagnostics : \(zip.path)")
                NSWorkspace.shared.activateFileViewerSelecting([zip])
                try? FileManager.default.removeItem(at: work)
                return
            }
            log("diagnostics : échec vers \(dir.path) — \(out)")
        }
        alert(L("Export failed"), L("The zip could not be written. The files are in %@", work.path))
        NSWorkspace.shared.activateFileViewerSelecting([work])
    }

    static func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
