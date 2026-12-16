// iMacLink — protocole partagé entre Host et Viewer (version 3).
//
// Tout passe en TCP (Network.framework). Chaque message :
//   [u32 type][u32 longueur][payload]   (little-endian)
//
// Deux connexions par session, ouvertes par le Host :
//   - canal 0 « vidéo »   : hello, config, images, acks, demande d'image clé
//   - canal 1 « contrôle » : curseur, ping, son, volume, veille de l'écran, journaux, au revoir,
//     réglages de l'iMac pilotés depuis le Mac, clavier et souris de l'iMac
//     (jamais bloqué derrière une grosse image)

import Foundation
import Network

enum Link {
    static let serviceType = "_imaclink._tcp"
    static let port: UInt16 = 47800
    static let protocolVersion: UInt32 = 3
    static let appVersion = "0.5.1"

    /// Une tuile = 64×64 px = 16×16 blocs de 4×4 px.
    static let tilePixels = 64
    static let blocksPerTile = tilePixels / 4                  // 16
    static func tileRowBytes(_ bytesPerBlock: Int) -> Int { blocksPerTile * bytesPerBlock }
    static func tileBytes(_ bytesPerBlock: Int) -> Int { blocksPerTile * blocksPerTile * bytesPerBlock }
    static let maxTileBytes = tileBytes(16)                    // 4096 (BC7)

    static func roundUp(_ v: Int, _ m: Int) -> Int { (v + m - 1) / m * m }

    static func tcpParameters(allowWiFi: Bool) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 3
        let params = NWParameters(tls: nil, tcp: tcp)
        params.serviceClass = .interactiveVideo
        params.includePeerToPeer = false
        if !allowWiFi {
            params.prohibitedInterfaceTypes = [.wifi, .cellular]
        }
        return params
    }
}

/// Format d'image envoyé au Viewer.
enum Codec: UInt32 {
    case bc7 = 1    // texture GPU, 1 octet/pixel, la meilleure qualité
    case bc1 = 2    // texture GPU, 0,5 octet/pixel
    case hevc = 3   // vidéo matérielle (VideoToolbox), pour les liens lents

    var bytesPerBlock: Int { self == .bc1 ? 8 : 16 }
    var isBlock: Bool { self != .hevc }
    var label: String {
        switch self {
        case .bc7: return "BC7"
        case .bc1: return "BC1"
        case .hevc: return "HEVC"
        }
    }
}

/// Ce que le Viewer sait faire (envoyé dans le hello).
struct ViewerCaps: OptionSet {
    let rawValue: UInt32
    static let bc7 = ViewerCaps(rawValue: 1 << 0)
    static let bc1 = ViewerCaps(rawValue: 1 << 1)
    static let hevc = ViewerCaps(rawValue: 1 << 2)
    static let audio = ViewerCaps(rawValue: 1 << 3)
    static let displaySleep = ViewerCaps(rawValue: 1 << 4)
    static let remoteSettings = ViewerCaps(rawValue: 1 << 5)   // réglages pilotables depuis le Mac
    static let input = ViewerCaps(rawValue: 1 << 6)            // clavier et souris de l'iMac vers le Mac
}

enum MsgType: UInt32 {
    case channel = 1        // H→V  u32 canal (0 vidéo, 1 contrôle)
    case hello = 2          // V→H  u32 version, u32 pxW, u32 pxH, f32 scale, u32 caps, str nom, str version app
    case config = 3         // H→V  u32 codec, u32 contentW, contentH, texW, texH
    case frame = 4          // H→V  (BC7/BC1) u32 frameId, u32 nbTuiles, puis tuiles
    case ack = 5            // V→H  u32 frameId, f32 temps de traitement côté iMac (ms)
    case cursorPos = 6      // H→V  f32 x, f32 y (normalisés 0…1), u32 visible
    case cursorImage = 7    // H→V  f32 w, f32 h (points), f32 hotX, f32 hotY, PNG
    case hevcFrame = 8      // H→V  u32 frameId, u32 flags (bit 0 = image clé), u32 nbParamSets,
                            //      [u32 len, octets]×n, u32 len, données (NAL préfixées 4 octets)
    case keyframeRequest = 9 // V→H  (vide) : le décodeur HEVC a besoin d'une image clé
    case ping = 10          // H→V  f64 heure d'envoi (horloge du Host)
    case pong = 11          // V→H  renvoie le payload du ping tel quel
    case audioFormat = 12   // H→V  f64 fréquence, u32 canaux
    case audioData = 13     // H→V  u32 nbFrames, PCM Int16 entrelacé
    case volume = 14        // H→V  f32 volume 0…1, u32 muet
    case displaySleep = 15  // H→V  u32 (1 = l'écran du Mac dort, 0 = il se réveille)
    case logRequest = 16    // H→V  (vide)
    case logData = 17       // V→H  texte UTF-8 (fin du journal du Viewer)
    case bye = 18           // H→V  u32 raison (ByeReason)
    case viewerState = 19   // V→H  JSON ViewerState (réglages et état de l'iMac)
    case viewerCommand = 20 // H→V  JSON ViewerCommand (changer un réglage, agir sur l'iMac)
    case input = 21         // V→H  u32 InputKind, puis les champs de l'évènement (voir InputKind)
}

enum ByeReason: UInt32 {
    case stopped = 1        // l'utilisateur a arrêté la diffusion
    case sleeping = 2       // le Mac part en veille : il reviendra
    case quitting = 3       // l'app Host se ferme
    case reconfiguring = 4  // changement de réglage, reconnexion immédiate
}

/// Évènements clavier/souris de l'iMac renvoyés au Mac (message .input).
/// Coordonnées normalisées 0…1, origine en haut à gauche de l'écran de l'iMac.
enum InputKind: UInt32 {
    case mouseMove = 1      // f32 x, f32 y, u32 boutons enfoncés (bit 0 gauche, 1 droit, 2 autre)
    case mouseButton = 2    // f32 x, f32 y, u32 bouton (0 gauche, 1 droit, 2 autre), u32 enfoncé, u32 nb de clics
    case scroll = 3         // f32 dx, f32 dy, u32 précis (trackpad, Magic Mouse), u32 phase, u32 phase d'inertie
    case key = 4            // u32 code de touche, u32 enfoncée, u32 modificateurs, u32 répétition
    case flags = 5          // u32 code de touche, u32 modificateurs (touche de modification seule)
    case releaseAll = 6     // (vide) relâcher tout ce qui est enfoncé
}

/// État de l'iMac, envoyé au Mac à la connexion et à chaque changement.
struct ViewerState: Codable, Equatable {
    var keepAwake = 2               // 0 jamais, 1 quand le Mac est connecté, 2 toujours
    var sleepDisplayWithHost = true
    var blankAfterMinutes = 5       // 0 = jamais
    var audioEnabled = true
    var audioBufferMs = 60
    var wiredOnly = true
    var timeoutSeconds = 4
    var showStats = false
    var launchAtLogin = false
    var brightness = -1.0           // 0…1, -1 si inconnue
    var energySleepMinutes = -1     // veille système de l'iMac (pmset), -1 si inconnue
    var wakeOnNetwork = false
    var autoRestart = false
    var macAddresses: [String] = [] // cartes filaires, pour le réveil par le réseau
    var model = ""
    var osVersion = ""

    var energyRecommended: Bool { energySleepMinutes == 0 && wakeOnNetwork && autoRestart }
}

/// Ordre du Mac vers l'iMac. `key` dit quoi faire, une seule des valeurs sert.
struct ViewerCommand: Codable {
    var key: String
    var int: Int?
    var bool: Bool?
    var double: Double?
    var string: String?

    init(_ key: String, int: Int? = nil, bool: Bool? = nil, double: Double? = nil, string: String? = nil) {
        self.key = key; self.int = int; self.bool = bool; self.double = double; self.string = string
    }
}

enum JSONWire {
    static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }
    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Écriture / lecture binaire

struct ByteWriter {
    var data = Data()

    init(capacity: Int = 64) { data.reserveCapacity(capacity) }

    mutating func u16(_ v: UInt16) {
        data.append(UInt8(v & 0xff)); data.append(UInt8(v >> 8))
    }
    mutating func u32(_ v: UInt32) {
        data.append(UInt8(v & 0xff)); data.append(UInt8((v >> 8) & 0xff))
        data.append(UInt8((v >> 16) & 0xff)); data.append(UInt8(v >> 24))
    }
    mutating func u64(_ v: UInt64) {
        u32(UInt32(truncatingIfNeeded: v)); u32(UInt32(truncatingIfNeeded: v >> 32))
    }
    mutating func f32(_ v: Float) { u32(v.bitPattern) }
    mutating func f64(_ v: Double) { u64(v.bitPattern) }
    mutating func string(_ s: String) {
        let utf8 = Data(s.utf8)
        u32(UInt32(utf8.count))
        data.append(utf8)
    }
    mutating func bytes(_ d: Data) { data.append(d) }
    mutating func bytes(_ p: UnsafeRawPointer, _ n: Int) {
        data.append(p.assumingMemoryBound(to: UInt8.self), count: n)
    }

    /// Message complet prêt à envoyer (en-tête + payload).
    static func message(_ type: MsgType, _ payload: Data) -> Data {
        var w = ByteWriter(capacity: payload.count + 8)
        w.u32(type.rawValue)
        w.u32(UInt32(payload.count))
        w.data.append(payload)
        return w.data
    }
}

extension Data {
    func u16(at off: Int) -> UInt16 {
        let i = startIndex + off
        return UInt16(self[i]) | (UInt16(self[i + 1]) << 8)
    }
    func u32(at off: Int) -> UInt32 {
        let i = startIndex + off
        return UInt32(self[i]) | (UInt32(self[i + 1]) << 8)
            | (UInt32(self[i + 2]) << 16) | (UInt32(self[i + 3]) << 24)
    }
    func u64(at off: Int) -> UInt64 {
        UInt64(u32(at: off)) | (UInt64(u32(at: off + 4)) << 32)
    }
    func f32(at off: Int) -> Float { Float(bitPattern: u32(at: off)) }
    func f64(at off: Int) -> Double { Double(bitPattern: u64(at: off)) }

    /// Lit une chaîne [u32 longueur][UTF-8]. Renvoie nil si le message est trop court.
    func string(at off: Int) -> (String, Int)? {
        guard off + 4 <= count else { return nil }
        let len = Int(u32(at: off))
        guard len >= 0, off + 4 + len <= count else { return nil }
        let start = startIndex + off + 4
        let s = String(decoding: self[start..<(start + len)], as: UTF8.self)
        return (s, off + 4 + len)
    }
}

// MARK: - Framing sur NWConnection

extension NWConnection {
    /// Lit des messages en boucle. `onMessage` est appelé sur la queue de la connexion.
    func readMessages(_ onMessage: @escaping (MsgType, Data) -> Void,
                      onClose: @escaping () -> Void) {
        receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] header, _, isComplete, error in
            guard let self = self else { return }
            guard error == nil, let header = header, header.count == 8 else { onClose(); return }
            let rawType = header.u32(at: 0)
            let length = Int(header.u32(at: 4))
            if length > 512 * 1024 * 1024 { onClose(); return } // garde-fou

            let deliver: (Data) -> Void = { body in
                if let type = MsgType(rawValue: rawType) { onMessage(type, body) }
                self.readMessages(onMessage, onClose: onClose)
            }
            if length == 0 {
                if isComplete { onClose(); return }
                deliver(Data())
                return
            }
            self.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, err in
                guard err == nil, let body = body, body.count == length else { onClose(); return }
                deliver(body)
            }
        }
    }

    func sendMessage(_ type: MsgType, _ payload: Data = Data(), done: ((NWError?) -> Void)? = nil) {
        send(content: ByteWriter.message(type, payload), completion: .contentProcessed { err in
            done?(err)
        })
    }
}

/// Petit compteur thread-safe pour les stats.
final class RateMeter {
    private let lock = NSLock()
    private var frames = 0
    private var bytes = 0
    private var last = Date()
    private(set) var fps: Double = 0
    private(set) var mbps: Double = 0

    func add(bytes n: Int) {
        lock.lock(); frames += 1; bytes += n; lock.unlock()
    }

    /// À appeler régulièrement ; renvoie (images/s, Mbit/s).
    func sample() -> (Double, Double) {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let dt = now.timeIntervalSince(last)
        if dt > 0.25 {
            fps = Double(frames) / dt
            mbps = Double(bytes) * 8 / dt / 1_000_000
            frames = 0; bytes = 0; last = now
        }
        return (fps, mbps)
    }
}

/// Valeur protégée par un verrou (lue et écrite depuis plusieurs queues).
final class Locked<T> {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&value); lock.unlock() }
}

/// Modèle du Mac (ex. « iMac17,1 », « Mac16,8 »).
func machineModel() -> String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    guard size > 0 else { return "inconnu" }
    var buf = [CChar](repeating: 0, count: size)
    sysctlbyname("hw.model", &buf, &size, nil, 0)
    return String(cString: buf)
}
