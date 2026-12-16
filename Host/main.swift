// iMacLink Host — app de barre de menus sur le Mac principal.
// Clic : panneau de réglages. Clic droit : démarrer/arrêter, réveiller l'iMac, quitter.

import AppKit
import CoreGraphics

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = HostSession()
    private let power = PowerManager.shared
    private var statusBar: StatusBarController?
    private var snapshots: AnyObject?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Le mode captures tourne à côté du Host déjà lancé : journal à part, sinon les deux
        // processus écrivent dans Host.log en même temps et mélangent leurs lignes.
        Log.shared.setup(role: CommandLine.arguments.contains("--snapshots") ? "Host-snapshots" : "Host")
        // Anglais par défaut ; le choix est fait dans le panneau (globe, en bas).
        L10n.shared.use(UserDefaults.standard.string(forKey: "language") ?? L10n.defaultCode)
        log("iMacLink Host \(Link.appVersion) — \(machineModel()), macOS \(ProcessInfo.processInfo.operatingSystemVersionString), langue \(L10n.shared.code)")

        // Mode captures : on photographie le panneau dans toutes les langues, puis on quitte.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshots") {
            let path = i + 1 < args.count ? args[i + 1] : "~/Desktop/iMacLink snapshots"
            let dir = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            if #available(macOS 14.0, *) {
                let runner = SnapshotRunner(session: session, outDir: dir)
                snapshots = runner
                runner.start()
            } else {
                log("captures : il faut macOS 14 ou plus récent")
                NSApp.terminate(nil)
            }
            return
        }

        power.setup()

        let bar = StatusBarController(session: session, onQuit: { [weak self] in self?.quit() })
        statusBar = bar
        power.onStatus = { message in bar.flash(message); bar.refresh() }
        session.onStatus = { _ in bar.refresh() }
        session.onStats = { _ in bar.refresh() }
        session.onStateChange = { bar.refresh() }

        if !Permissions.screenRecording {
            CGRequestScreenCaptureAccess()
            log("permission d'enregistrement de l'écran manquante")
            // Premier lancement : on ouvre le panneau pour montrer quoi faire.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { bar.showPanel() }
            return
        }
        session.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard snapshots == nil else { return }  // mode captures : rien n'a été démarré
        session.stop(reason: .quitting)
        power.shutdown()
    }

    private func quit() {
        session.stop(reason: .quitting)
        power.shutdown()
        // Laisse partir le message d'au revoir à l'iMac.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
