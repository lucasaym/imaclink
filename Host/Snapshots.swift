// Captures du panneau dans toutes les langues, pour vérifier que rien ne déborde ni ne se chevauche.
//
//   open -n -a "iMacLink Host" --args --snapshots ~/Downloads/iMacLink-0.5.0/snapshots
//
// Affiche le panneau avec des données fictives (un iMac connecté) dans une fenêtre, page par page
// et langue par langue, l'enregistre en PNG, puis l'app se ferme. Aucun réglage n'est modifié et
// la vraie session n'est pas démarrée. Il faut l'autorisation « Enregistrement de l'écran ».

import AppKit
import SwiftUI
import ScreenCaptureKit

@available(macOS 14.0, *)
@MainActor
final class SnapshotRunner {
    static let pages = ["home", "display", "input", "energy", "imac", "advanced", "about"]

    private let model: HostModel
    private let window: NSWindow
    private let outDir: URL
    private var jobs: [(code: String, page: String)] = []
    private var saved = 0

    init(session: HostSession, outDir: URL) {
        session.loadDemoState()
        model = HostModel(session: session)
        model.persist = false
        model.visible = true
        self.outDir = outDir
        window = NSWindow(contentRect: NSRect(origin: .zero, size: PanelView.size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .windowBackgroundColor
        window.level = .floating
        window.contentView = NSHostingView(rootView: PanelView(model: model))
        if let screen = NSScreen.main {
            window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.maxY - 40))
        }
        for lang in L10n.languages {
            for page in SnapshotRunner.pages { jobs.append((lang.code, page)) }
        }
    }

    func start() {
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            log("captures : dossier impossible à créer (\(error.localizedDescription))")
            NSApp.terminate(nil)
            return
        }
        log("captures : \(jobs.count) images vers \(outDir.path)")
        window.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.next() }
    }

    private func next() {
        guard !jobs.isEmpty else { finish(); return }
        let job = jobs.removeFirst()
        L10n.shared.use(job.code)
        model.showAbout = job.page == "about"
        model.openSection = (job.page == "home" || job.page == "about") ? "" : job.page
        model.objectWillChange.send()
        // Le temps que SwiftUI mette en page et que la fenêtre soit redessinée.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.capture("\(job.code)-\(job.page)") }
    }

    private func capture(_ name: String) {
        let windowID = CGWindowID(window.windowNumber)
        let scale = window.backingScaleFactor
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
            DispatchQueue.main.async {
                // Pas de liste du tout : macOS refuse l'enregistrement de l'écran à cette copie de l'app
                // (nouvelle signature après chaque compilation). Inutile de réessayer 126 fois.
                guard let content = content else {
                    log("captures : arrêt — macOS refuse l'enregistrement de l'écran à cette copie de l'app (\(error?.localizedDescription ?? "?")). Autorise « iMacLink Host » dans Réglages Système › Confidentialité et sécurité › Enregistrement de l'écran, puis relance la commande.")
                    Permissions.openSettings("Privacy_ScreenCapture")
                    self.finish()
                    return
                }
                guard let scWindow = content.windows.first(where: { $0.windowID == windowID }) else {
                    log("captures : fenêtre introuvable — \(error?.localizedDescription ?? "autorisation d'enregistrement de l'écran ?")")
                    self.next()
                    return
                }
                let filter = SCContentFilter(desktopIndependentWindow: scWindow)
                let config = SCStreamConfiguration()
                config.width = Int(PanelView.size.width * scale)
                config.height = Int(PanelView.size.height * scale)
                config.showsCursor = false
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, err in
                    DispatchQueue.main.async {
                        if let img = image {
                            self.save(img, name)
                        } else {
                            log("captures : \(name) — \(err?.localizedDescription ?? "?")")
                        }
                        self.next()
                    }
                }
            }
        }
    }

    private func save(_ image: CGImage, _ name: String) {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: outDir.appendingPathComponent(name + ".png"))
            saved += 1
        } catch {
            log("captures : \(name) non enregistrée — \(error.localizedDescription)")
        }
    }

    private func finish() {
        log("captures : \(saved) images enregistrées dans \(outDir.path)")
        window.orderOut(nil)
        NSApp.terminate(nil)
    }
}
