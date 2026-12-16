// Énergie côté iMac : l'équivalent de caffeinate, la veille de l'écran pilotée par le Mac,
// les réglages pmset recommandés et le lancement automatique (avec relance après plantage).

import AppKit
import IOKit.pwr_mgt

final class ViewerPower {
    private var systemAssertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var activityID: IOPMAssertionID = 0
    private(set) var displaySleptByUs = false

    /// caffeinate -i (système éveillé) et -d (écran allumé), activés ou relâchés selon l'état.
    func update(keepSystemAwake: Bool, keepDisplayAwake: Bool) {
        set(&systemAssertion, type: "PreventUserIdleSystemSleep", on: keepSystemAwake,
            reason: "iMacLink Viewer: the iMac stays reachable by the Mac")
        set(&displayAssertion, type: "PreventUserIdleDisplaySleep", on: keepDisplayAwake,
            reason: "iMacLink Viewer: the iMac is showing the Mac")
    }

    private func set(_ id: inout IOPMAssertionID, type: String, on: Bool, reason: String) {
        if on && id == 0 {
            var newID: IOPMAssertionID = 0
            if IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                           reason as CFString, &newID) == kIOReturnSuccess {
                id = newID
                log("énergie : \(type) activé")
            }
        } else if !on && id != 0 {
            IOPMAssertionRelease(id)
            id = 0
            log("énergie : \(type) relâché")
        }
    }

    /// Éteint l'écran de l'iMac (l'iMac, lui, reste éveillé et connecté).
    func sleepDisplay(reason: String) {
        set(&displayAssertion, type: "PreventUserIdleDisplaySleep", on: false, reason: "")
        log("écran de l'iMac éteint : \(reason)")
        displaySleptByUs = true
        ViewerPower.run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// Rallume l'écran (activité utilisateur simulée, comme un mouvement de souris).
    func wakeDisplay(reason: String) {
        if displaySleptByUs { log("écran de l'iMac rallumé : \(reason)") }
        displaySleptByUs = false
        var id = activityID
        if IOPMAssertionDeclareUserActivity("iMacLink" as CFString, kIOPMUserActiveLocal, &id) == kIOReturnSuccess {
            activityID = id
        }
    }

    func releaseAll() {
        update(keepSystemAwake: false, keepDisplayAwake: false)
        if activityID != 0 { IOPMAssertionRelease(activityID); activityID = 0 }
    }

    // MARK: Réglages pmset de l'iMac

    struct EnergyStatus {
        var sleepMinutes: Int?
        var wakeOnNetwork = false
        var autoRestart = false

        var isRecommended: Bool { sleepMinutes == 0 && wakeOnNetwork && autoRestart }
        var text: String {
            let sleep: String
            if let m = sleepMinutes { sleep = m == 0 ? L("never") + " ✓" : L("%@ min", String(m)) + " ✗" } else { sleep = "?" }
            return L("System sleep: %@ · wake on network: %@ · restart after power loss: %@",
                     sleep, wakeOnNetwork ? L("yes") + " ✓" : L("no") + " ✗", autoRestart ? L("yes") + " ✓" : L("no") + " ✗")
        }
    }

    static func energyStatus() -> EnergyStatus {
        var st = EnergyStatus()
        let out = run("/usr/bin/pmset", ["-g"]).1
        for raw in out.split(separator: "\n") {
            let parts = raw.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let key = String(parts[0]), value = String(parts[1])
            switch key {
            case "sleep": st.sleepMinutes = Int(value)
            case "womp": st.wakeOnNetwork = value == "1"
            case "autorestart": st.autoRestart = value == "1"
            default: break
            }
        }
        return st
    }

    /// pmset -a sleep 0 womp 1 autorestart 1 powernap 0 (mot de passe administrateur demandé).
    /// La veille de l'écran n'est pas touchée.
    static func applyRecommendedEnergy() -> String? {
        runAsAdmin("/usr/bin/pmset -a sleep 0 womp 1 autorestart 1 powernap 0")
    }

    // MARK: Lancement automatique (LaunchAgent, relance si l'app plante)

    static let agentLabel = "com.lucasaymard.imaclink.viewer"

    static var agentURL: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return lib.appendingPathComponent("LaunchAgents/\(agentLabel).plist")
    }

    static var launchAtLogin: Bool { FileManager.default.fileExists(atPath: agentURL.path) }

    /// Écrit (ou retire) ~/Library/LaunchAgents/com.lucasaymard.imaclink.viewer.plist.
    /// Pris en compte à la prochaine ouverture de session : RunAtLoad + KeepAlive (relance après plantage,
    /// mais pas après ⌘Q).
    static func setLaunchAtLogin(_ on: Bool) -> String? {
        let url = agentURL
        if !on {
            do {
                if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
                log("ouverture de session : agent retiré")
                return nil
            } catch { return error.localizedDescription }
        }
        guard let exe = Bundle.main.executablePath else { return L("App path not found") }
        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
            "ThrottleInterval": 5,
        ]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: url, options: .atomic)
            log("ouverture de session : agent installé (\(exe))")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Outils

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        p.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func runAsAdmin(_ shell: String) -> String? {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        _ = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
        if let e = error {
            let msg = e[NSAppleScript.errorMessage] as? String ?? "\(e)"
            log("admin : échec — \(msg)")
            return msg
        }
        log("admin : \(shell)")
        return nil
    }
}
