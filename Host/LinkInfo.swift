// Nature du lien vers l'iMac, lue sur le chemin réel de la connexion.
// Le Wi-Fi n'est JAMAIS pris pour du filaire.

import Foundation
import Network
import Darwin

struct LinkInfo {
    enum Kind: String { case thunderbolt, ethernet, wifi, other }

    var kind: Kind = .other
    var interface = "?"
    var baudrate: UInt64 = 0          // bit/s annoncés par l'interface (0 = inconnu)
    var capacityGuess: Double = 500e6 // bit/s utilisables estimés au départ

    var label: String {
        let speed = baudrate > 0 ? " " + LinkInfo.format(Double(baudrate)) : ""
        switch kind {
        case .thunderbolt: return "Thunderbolt Bridge (\(interface))\(speed)"
        case .ethernet: return "Ethernet (\(interface))\(speed)"
        case .wifi: return "Wi-Fi (\(interface))\(speed)"
        case .other: return L("Link %@", interface) + speed
        }
    }

    static func format(_ bps: Double) -> String {
        bps >= 1e9 ? String(format: "%.1f Gbit/s", bps / 1e9) : String(format: "%.0f Mbit/s", bps / 1e6)
    }

    static func from(path: NWPath?) -> LinkInfo {
        var info = LinkInfo()
        guard let path = path, let iface = path.availableInterfaces.first else { return info }
        info.interface = iface.name
        info.baudrate = baudrate(of: iface.name)

        if iface.type == .wifi || path.usesInterfaceType(.wifi) {
            info.kind = .wifi
        } else if iface.name.hasPrefix("bridge") || iface.name.hasPrefix("thunderbolt") {
            info.kind = .thunderbolt
        } else if iface.type == .wiredEthernet {
            info.kind = .ethernet
        } else {
            info.kind = .other
        }

        let b = Double(info.baudrate)
        switch info.kind {
        case .thunderbolt:
            info.capacityGuess = b >= 1e9 ? b * 0.7 : 8e9      // TB2 bridge : ~8–10 Gbit/s utiles
        case .ethernet:
            info.capacityGuess = (b > 0 ? b : 1e9) * 0.9
        case .wifi:
            info.capacityGuess = b > 0 ? b * 0.35 : 200e6      // le Wi-Fi tient rarement plus du tiers du PHY
        case .other:
            info.capacityGuess = b > 0 ? b * 0.6 : 500e6
        }
        return info
    }

    /// Débit annoncé par l'interface (if_data.ifi_baudrate). 0 si inconnu.
    static func baudrate(of name: String) -> UInt64 {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return 0 }
        defer { freeifaddrs(ifap) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = cursor {
            let ifa = cur.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               String(cString: ifa.ifa_name) == name, let raw = ifa.ifa_data {
                let data = raw.assumingMemoryBound(to: if_data.self).pointee
                return UInt64(data.ifi_baudrate)
            }
            cursor = ifa.ifa_next
        }
        return 0
    }
}
