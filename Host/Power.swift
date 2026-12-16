// Énergie côté Mac : ce qui est utile dans caffeinate et Amphetamine, intégré à iMacLink.
//
// - Empêcher la veille du Mac : jamais / pendant la diffusion / toujours (tant que l'app tourne).
// - Garder l'écran du Mac allumé (sinon sa mise en veille éteint aussi l'iMac).
// - Mode capot fermé (MacBook) : le Mac reste éveillé capot fermé, même sans écran physique.
//   macOS ne le permet qu'avec `pmset disablesleep 1` (droits administrateur). iMacLink installe
//   une seule fois une règle sudo limitée à ces deux commandes exactes, puis l'active et la coupe
//   tout seul. Garde-fous : coupé sous 20 % de batterie sur batterie, en surchauffe critique,
//   2 minutes après la perte de l'iMac, à la fermeture de l'app, et rétabli au lancement suivant
//   si l'app a planté.
// - Lancer à l'ouverture de session.

import AppKit
import IOKit.pwr_mgt
import IOKit.ps
import ServiceManagement

enum SleepMode: Int {
    case never = 0, whileStreaming = 1, always = 2
}

final class PowerManager {
    static let shared = PowerManager()
    var onStatus: ((String) -> Void)?

    private let defaults = UserDefaults.standard
    private var sleepAssertion: IOPMAssertionID = 0
    private var displayAssertion: IOPMAssertionID = 0
    private var sessionActive = false
    private var releaseWork: DispatchWorkItem?
    private var safetyTimer: Timer?
    private(set) var clamshellOn = false
    /// Phrase anglaise (traduite à l'affichage par L()).
    private(set) var lastClamshellProblem: String?

    static let sudoersPath = "/etc/sudoers.d/imaclink"
    static let batteryFloor = 20

    // MARK: Réglages

    var sleepMode: SleepMode {
        get { SleepMode(rawValue: defaults.object(forKey: "power.sleepMode") as? Int ?? 1) ?? .whileStreaming }
        set { defaults.set(newValue.rawValue, forKey: "power.sleepMode"); refresh() }
    }
    var keepDisplayOn: Bool {
        get { defaults.bool(forKey: "power.keepDisplayOn") }
        set { defaults.set(newValue, forKey: "power.keepDisplayOn"); refresh() }
    }
    var closedLid: Bool {
        get { defaults.bool(forKey: "power.closedLid") }
        set { defaults.set(newValue, forKey: "power.closedLid"); refresh() }
    }

    // MARK: Cycle de vie

    func setup() {
        // L'app a planté avec le mode capot fermé actif : on remet la veille normale.
        if defaults.bool(forKey: "power.clamshellApplied") {
            log("énergie : mode capot fermé resté actif (plantage ?), rétablissement de la veille")
            _ = runDisableSleep(false)
        }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(t, forMode: .common)
        safetyTimer = t
        refresh()
    }

    func shutdown() {
        releaseWork?.cancel()
        setAssertion(&sleepAssertion, type: "PreventUserIdleSystemSleep", on: false, reason: "")
        setAssertion(&displayAssertion, type: "PreventUserIdleDisplaySleep", on: false, reason: "")
        if clamshellOn { setClamshell(false) }
    }

    /// Appelé quand un iMac se connecte (true) ou se déconnecte (false).
    func setSessionActive(_ active: Bool) {
        guard active != sessionActive else { return }
        sessionActive = active
        refresh()
    }

    func refresh() {
        let wantSleep: Bool
        switch sleepMode {
        case .never: wantSleep = false
        case .whileStreaming: wantSleep = sessionActive
        case .always: wantSleep = true
        }
        setAssertion(&sleepAssertion, type: "PreventUserIdleSystemSleep", on: wantSleep,
                     reason: "iMacLink: keeping the Mac awake for the iMac")
        setAssertion(&displayAssertion, type: "PreventUserIdleDisplaySleep",
                     on: keepDisplayOn && sessionActive, reason: "iMacLink: keeping the display on")

        // Mode capot fermé
        let problem = safetyProblem()
        let wantClamshell = closedLid && PowerManager.hasBattery && problem == nil
        if wantClamshell && sessionActive {
            releaseWork?.cancel(); releaseWork = nil
            if !clamshellOn { setClamshell(true) }
        } else if clamshellOn {
            if let p = problem {
                log("énergie : mode capot fermé coupé — \(p)")
                onStatus?(L("Closed-lid mode turned off: %@", p))
                setClamshell(false)
            } else if !closedLid {
                setClamshell(false)
            } else if !sessionActive && releaseWork == nil {
                // L'iMac est parti : on laisse 2 minutes pour une reconnexion avant de rendre la veille.
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    self.releaseWork = nil
                    if !self.sessionActive && self.clamshellOn { self.setClamshell(false) }
                }
                releaseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: work)
            }
        }
    }

    // MARK: Assertions (caffeinate)

    private func setAssertion(_ id: inout IOPMAssertionID, type: String, on: Bool, reason: String) {
        if on && id == 0 {
            var newID: IOPMAssertionID = 0
            let r = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                reason as CFString, &newID)
            if r == kIOReturnSuccess { id = newID; log("énergie : \(type) activé") }
        } else if !on && id != 0 {
            IOPMAssertionRelease(id)
            id = 0
            log("énergie : \(type) relâché")
        }
    }

    // MARK: Mode capot fermé

    private func setClamshell(_ on: Bool) {
        if runDisableSleep(on) {
            clamshellOn = on
            lastClamshellProblem = nil
            log("énergie : mode capot fermé \(on ? "activé" : "désactivé")")
        } else if on {
            let problem = LKey("Authorization missing (Energy › Install authorization…)")
            lastClamshellProblem = problem
            onStatus?(L("Closed-lid mode: %@", L(problem)))
        }
    }

    /// `sudo -n /usr/bin/pmset -a disablesleep 0|1` (sans mot de passe grâce à la règle installée).
    private func runDisableSleep(_ on: Bool) -> Bool {
        let (code, out) = PowerManager.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", on ? "1" : "0"])
        if code != 0 { log("énergie : pmset disablesleep \(on ? 1 : 0) a échoué (\(code)) \(out)") }
        let ok = code == 0
        if ok { defaults.set(on, forKey: "power.clamshellApplied") }
        return ok
    }

    var clamshellAuthorized: Bool {
        PowerManager.run("/usr/bin/sudo", ["-n", "-l", "/usr/bin/pmset", "-a", "disablesleep", "1"]).0 == 0
    }

    /// Installe la règle sudo (une seule demande de mot de passe administrateur).
    func installAuthorization() -> String? {
        let user = NSUserName()
        guard user.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            return L("Unexpected user name: %@", user)
        }
        let rule = "\(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1"
        let shell = "/bin/mkdir -p /etc/sudoers.d && /usr/bin/printf '%s\\n' '\(rule)' > /tmp/imaclink.sudoers"
            + " && /usr/sbin/visudo -cf /tmp/imaclink.sudoers"
            + " && /usr/bin/install -m 0440 -o root -g wheel /tmp/imaclink.sudoers \(PowerManager.sudoersPath)"
            + " ; /bin/rm -f /tmp/imaclink.sudoers"
        if let err = PowerManager.runAsAdmin(shell) { return err }
        return clamshellAuthorized ? nil
            : L("The rule is installed but sudo does not read it (check that /etc/sudoers contains “#includedir /private/etc/sudoers.d”).")
    }

    func removeAuthorization() -> String? {
        if clamshellOn { setClamshell(false) }
        return PowerManager.runAsAdmin("/bin/rm -f \(PowerManager.sudoersPath)")
    }

    private func safetyProblem() -> String? {
        if ProcessInfo.processInfo.thermalState == .critical { return L("overheating") }
        let b = PowerManager.battery()
        if b.present && !b.onAC && b.percent < PowerManager.batteryFloor {
            return L("battery below %@", "\(PowerManager.batteryFloor) %")
        }
        return nil
    }

    // MARK: Lancement à l'ouverture de session

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log("ouverture de session : \(error.localizedDescription)")
                onStatus?(L("Open at login: %@", error.localizedDescription))
            }
        }
    }

    // MARK: Batterie

    static var hasBattery: Bool { battery().present }

    static func battery() -> (present: Bool, onAC: Bool, percent: Int) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (false, true, 100)
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (true, onAC, max > 0 ? cur * 100 / max : cur)
        }
        return (false, true, 100)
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

    /// Commande shell avec la boîte de dialogue « mot de passe administrateur » de macOS.
    /// Renvoie nil si tout s'est bien passé, sinon le message d'erreur.
    static func runAsAdmin(_ shell: String) -> String? {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let e = error {
            let msg = e[NSAppleScript.errorMessage] as? String ?? "\(e)"
            log("admin : échec — \(msg)")
            return msg
        }
        return nil
    }
}
