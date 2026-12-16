// Clavier et souris de l'iMac → Mac, réveil de l'iMac par le réseau, état des autorisations.

import AppKit
import CoreGraphics
import IOKit.pwr_mgt
import Darwin

// MARK: - Clavier et souris de l'iMac

/// Rejoue sur le Mac les évènements envoyés par le Viewer (message .input).
/// Il faut l'autorisation « Accessibilité » : sans elle, macOS ignore les évènements sans rien dire.
final class InputInjector {
    private let source = CGEventSource(stateID: .hidSystemState)
    private var flags: CGEventFlags = []
    private var buttons: UInt32 = 0
    private var lastPoint = CGPoint.zero
    private var scrollRemainder = (x: 0.0, y: 0.0)
    private var activityID: IOPMAssertionID = 0
    private var lastActivity: CFAbsoluteTime = 0
    private var warnedUntrusted = false
    private var trusted = false
    private var trustedCheckedAt: CFAbsoluteTime = 0

    /// L'autorisation Accessibilité, revérifiée au plus une fois par seconde (la souris envoie ~120 évènements/s).
    private var isTrusted: Bool {
        let now = CFAbsoluteTimeGetCurrent()
        if now - trustedCheckedAt > 1 {
            trustedCheckedAt = now
            trusted = Permissions.accessibility
        }
        return trusted
    }

    /// Main uniquement. `display` = l'écran du Mac affiché sur l'iMac.
    func handle(_ body: Data, display: CGDirectDisplayID) {
        guard body.count >= 4, let kind = InputKind(rawValue: body.u32(at: 0)) else { return }
        guard isTrusted else {
            if !warnedUntrusted {
                warnedUntrusted = true
                log("clavier/souris de l'iMac : autorisation Accessibilité manquante, évènements ignorés")
            }
            return
        }
        warnedUntrusted = false
        switch kind {
        case .mouseMove where body.count >= 16:
            let p = point(body, 4, display)
            let held = body.u32(at: 12)
            buttons = held
            let type: CGEventType
            let button: CGMouseButton
            if held & 1 != 0 { type = .leftMouseDragged; button = .left }
            else if held & 2 != 0 { type = .rightMouseDragged; button = .right }
            else if held & 4 != 0 { type = .otherMouseDragged; button = .center }
            else { type = .mouseMoved; button = .left }
            postMouse(type, p, button, clicks: nil)

        case .mouseButton where body.count >= 24:
            let p = point(body, 4, display)
            let which = body.u32(at: 12), down = body.u32(at: 16) != 0
            let clicks = Int64(max(1, body.u32(at: 20)))
            let bit: UInt32 = which == 0 ? 1 : which == 1 ? 2 : 4
            if down { buttons |= bit } else { buttons &= ~bit }
            let type: CGEventType
            let button: CGMouseButton
            switch which {
            case 0: type = down ? .leftMouseDown : .leftMouseUp; button = .left
            case 1: type = down ? .rightMouseDown : .rightMouseUp; button = .right
            default: type = down ? .otherMouseDown : .otherMouseUp; button = .center
            }
            postMouse(type, p, button, clicks: clicks)
            if down { declareActivity() }

        case .scroll where body.count >= 24:
            let dx = Double(body.f32(at: 4)), dy = Double(body.f32(at: 8))
            let precise = body.u32(at: 12) != 0
            let phase = body.u32(at: 16), momentum = body.u32(at: 20)
            // Les valeurs entières perdent les petits déplacements : on garde le reste pour la suite.
            let fx = dx + scrollRemainder.x, fy = dy + scrollRemainder.y
            let ix = fx.rounded(.towardZero), iy = fy.rounded(.towardZero)
            scrollRemainder = (fx - ix, fy - iy)
            guard let ev = CGEvent(scrollWheelEvent2Source: source, units: precise ? .pixel : .line,
                                   wheelCount: 2, wheel1: Int32(iy), wheel2: Int32(ix), wheel3: 0) else { return }
            if precise {
                ev.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                ev.setIntegerValueField(.scrollWheelEventScrollPhase, value: InputInjector.scrollPhase(phase))
                ev.setIntegerValueField(.scrollWheelEventMomentumPhase, value: InputInjector.momentumPhase(momentum))
            }
            ev.flags = flags
            ev.post(tap: .cghidEventTap)
            declareActivity()

        case .key where body.count >= 20:
            let code = CGKeyCode(truncatingIfNeeded: body.u32(at: 4))
            let down = body.u32(at: 8) != 0
            flags = CGEventFlags(rawValue: UInt64(body.u32(at: 12)))
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
            ev.flags = flags
            if body.u32(at: 16) != 0 { ev.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            ev.post(tap: .cghidEventTap)
            if down { declareActivity() }

        case .flags where body.count >= 12:
            let code = CGKeyCode(truncatingIfNeeded: body.u32(at: 4))
            flags = CGEventFlags(rawValue: UInt64(body.u32(at: 8)))
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) else { return }
            ev.type = .flagsChanged
            ev.flags = flags
            ev.post(tap: .cghidEventTap)

        case .releaseAll:
            releaseAll()

        default:
            break
        }
    }

    /// Connexion perdue en plein clic ou touche enfoncée : on relâche tout côté Mac.
    func releaseAll() {
        guard buttons != 0 || !flags.isEmpty else { scrollRemainder = (0, 0); return }
        guard isTrusted else { buttons = 0; flags = []; return }
        let ups: [(UInt32, CGEventType, CGMouseButton)] = [(1, .leftMouseUp, .left), (2, .rightMouseUp, .right),
                                                           (4, .otherMouseUp, .center)]
        for (bit, type, button) in ups where buttons & bit != 0 {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: lastPoint, mouseButton: button)?
                .post(tap: .cghidEventTap)
        }
        buttons = 0
        if !flags.isEmpty {
            // Touche ⌘ relâchée « à vide » pour remettre les modificateurs à zéro.
            if let ev = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: false) {
                ev.type = .flagsChanged
                ev.flags = []
                ev.post(tap: .cghidEventTap)
            }
            flags = []
        }
        scrollRemainder = (0, 0)
    }

    private func point(_ body: Data, _ off: Int, _ display: CGDirectDisplayID) -> CGPoint {
        let x = min(max(Double(body.f32(at: off)), 0), 1)
        let y = min(max(Double(body.f32(at: off + 4)), 0), 1)
        let b = CGDisplayBounds(display)
        let p = CGPoint(x: b.minX + x * (b.width - 1), y: b.minY + y * (b.height - 1))
        lastPoint = p
        return p
    }

    private func postMouse(_ type: CGEventType, _ p: CGPoint, _ button: CGMouseButton, clicks: Int64?) {
        guard let ev = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        if let c = clicks { ev.setIntegerValueField(.mouseEventClickState, value: c) }
        ev.flags = flags
        ev.post(tap: .cghidEventTap)
    }

    /// Réveille l'écran du Mac s'il dormait (comme une touche du clavier du Mac).
    private func declareActivity() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastActivity > 1 else { return }
        lastActivity = now
        var id = activityID
        if IOPMAssertionDeclareUserActivity("iMacLink: iMac keyboard and mouse" as CFString, kIOPMUserActiveLocal, &id) == kIOReturnSuccess {
            activityID = id
        }
    }

    /// NSEvent.Phase (iMac) → CGScrollPhase (Mac).
    private static func scrollPhase(_ p: UInt32) -> Int64 {
        if p & 1 != 0 { return 1 }      // began
        if p & 4 != 0 { return 2 }      // changed
        if p & 8 != 0 { return 4 }      // ended
        if p & 16 != 0 { return 8 }     // cancelled
        if p & 32 != 0 { return 128 }   // mayBegin
        return 0
    }

    /// Phase d'inertie NSEvent → CGMomentumScrollPhase.
    private static func momentumPhase(_ p: UInt32) -> Int64 {
        if p & 1 != 0 { return 1 }      // begin
        if p & 4 != 0 { return 2 }      // continue
        if p & 8 != 0 || p & 16 != 0 { return 3 } // end
        return 0
    }
}

// MARK: - Réveil de l'iMac par le réseau (Wake-on-LAN)

enum WakeOnLAN {
    /// Envoie le « paquet magique » à chaque adresse MAC, sur chaque interface filaire active du Mac.
    /// L'iMac doit avoir « Réveil par le réseau » activé (pmset womp 1, réglages recommandés du Viewer).
    @discardableResult
    static func send(to macs: [String]) -> Int {
        let packets = macs.compactMap { magicPacket(for: $0) }
        guard !packets.isEmpty else { return 0 }
        var sent = 0
        for iface in wiredInterfaces() {
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var yes: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))
            var index = UInt32(if_nametoindex(iface))
            if index == 0 { continue }
            // Sans ça, le broadcast part par l'interface principale (souvent le Wi-Fi).
            // 25 = IP_BOUND_IF (netinet/in.h).
            setsockopt(fd, IPPROTO_IP, 25, &index, socklen_t(MemoryLayout<UInt32>.size))
            for target in ["255.255.255.255", "169.254.255.255"] {
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = in_port_t(9).bigEndian
                addr.sin_addr.s_addr = inet_addr(target)
                for packet in packets {
                    let n = packet.withUnsafeBytes { buf -> Int in
                        withUnsafePointer(to: &addr) { p in
                            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                                sendto(fd, buf.baseAddress, buf.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                    if n == packet.count { sent += 1 }
                }
            }
        }
        log("réveil de l'iMac (Wake-on-LAN) : \(macs.joined(separator: ", ")) — \(sent) paquet(s) envoyé(s)")
        return sent
    }

    /// 6 × 0xFF puis 16 fois l'adresse MAC.
    static func magicPacket(for mac: String) -> Data? {
        let parts = mac.split(whereSeparator: { $0 == ":" || $0 == "-" }).compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6, parts != [0, 0, 0, 0, 0, 0] else { return nil }
        var d = Data(repeating: 0xFF, count: 6)
        for _ in 0..<16 { d.append(contentsOf: parts) }
        return d
    }

    /// Interfaces actives en IPv4, hors Wi-Fi et hors boucle locale (en*, bridge*, thunderbolt*).
    static func wiredInterfaces() -> [String] {
        var names: [String] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return names }
        defer { freeifaddrs(ifap) }
        let wifi = wifiInterfaceNames()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = cursor {
            let ifa = cur.pointee
            cursor = ifa.ifa_next
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(bitPattern: ifa.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("thunderbolt") else { continue }
            if wifi.contains(name) || names.contains(name) { continue }
            names.append(name)
        }
        return names
    }

    /// Noms des interfaces Wi-Fi (networksetup), pour ne pas réveiller l'iMac par là.
    private static func wifiInterfaceNames() -> Set<String> {
        let out = PowerManager.run("/usr/sbin/networksetup", ["-listallhardwareports"]).1
        var result = Set<String>()
        var isWiFi = false
        for line in out.split(separator: "\n") {
            if line.hasPrefix("Hardware Port:") {
                isWiFi = line.contains("Wi-Fi") || line.contains("AirPort")
            } else if line.hasPrefix("Device:"), isWiFi {
                result.insert(line.replacingOccurrences(of: "Device:", with: "").trimmingCharacters(in: .whitespaces))
            }
        }
        return result
    }
}

// MARK: - Autorisations macOS

enum Permissions {
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }
    static var accessibility: Bool { AXIsProcessTrusted() }

    /// Affiche la demande système d'Accessibilité (une seule fois par build).
    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
