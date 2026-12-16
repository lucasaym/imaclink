// Réglage automatique de la qualité (mode « Automatique »).
//
// Une échelle de paliers, du plus beau au plus léger :
//   BC7 60 i/s  →  BC1 60 i/s  →  BC1 30 i/s  →  HEVC 60 i/s
// Toutes les secondes, on regarde si le lien suit (images sautées, temps d'aller-retour).
// - Ça coince 2 secondes de suite : on descend d'un palier.
// - Tout va bien 5 secondes ET le palier du dessus tiendrait dans le débit mesuré : on remonte.
// Après une descente, la remontée est bloquée un moment (15 s, puis 30, 60…) pour éviter le yo-yo.
// Les 3 premières secondes (ouverture, changement de palier) ne comptent pas : la première image
// complète d'un écran 5K est forcément lente et faussait l'estimation du débit.
// Le palier qui a tenu 30 s est mémorisé par lien : la reconnexion suivante repart directement dessus.
// Toujours utilisé sur la pipeQueue du Host.

import Foundation

struct Rung: Equatable {
    let codec: Codec
    let fps: Int
    var label: String { "\(codec.label) \(fps) i/s" }                 // journaux
    var displayLabel: String { L("%@ · %@ fps", codec.label, String(fps)) } // interface
    var key: String { "\(codec.label)-\(fps)" }
}

enum Ladder {
    static let all: [Rung] = [
        Rung(codec: .bc7, fps: 60),
        Rung(codec: .bc1, fps: 60),
        Rung(codec: .bc1, fps: 30),
        Rung(codec: .hevc, fps: 60),
    ]

    static func rung(forKey key: String) -> Rung? { all.first { $0.key == key } }
}

final class Governor {
    private(set) var rungs: [Rung]
    private(set) var index: Int
    var pinned: Rung?
    private(set) var capacity: Double          // bit/s utilisables estimés
    private(set) var lastDecision = "ouverture"

    private var lz4Ratio = 0.7
    // Fenêtre en cours (1 s)
    private var captured = 0, dropped = 0, sentBytes = 0, dirtyPx = 0.0, worstAckMs = 0.0
    private var worstViewerMs = 0.0             // temps passé sur l'iMac (réception → image affichée)
    private var stallStreak = 0
    private var capacityBeforeBad = 0.0
    /// Ligne pour le journal quand une seconde a été écartée ; HostSession la vide après l'avoir écrite.
    var note = ""
    private var dirtyHistory: [Double] = []    // pixels modifiés par seconde, 20 dernières secondes
    private var bad = 0, good = 0, cooldown = 0, upBlocked = 0, backoff = 15
    private var warmup = 3

    init(caps: ViewerCaps, link: LinkInfo, pinned: Rung?, remembered: Rung? = nil) {
        var list = Ladder.all.filter { r in
            switch r.codec {
            case .bc7: return caps.contains(.bc7)
            case .bc1: return caps.contains(.bc1)
            case .hevc: return caps.contains(.hevc)
            }
        }
        if list.isEmpty { list = [Ladder.all[0]] }
        rungs = list
        capacity = link.capacityGuess
        self.pinned = pinned

        let wanted: Rung
        switch link.kind {
        case .thunderbolt: wanted = Rung(codec: .bc7, fps: 60)
        case .ethernet: wanted = link.capacityGuess >= 800e6 ? Rung(codec: .bc1, fps: 60) : Rung(codec: .bc1, fps: 30)
        case .wifi: wanted = Rung(codec: .hevc, fps: 60)
        case .other: wanted = Rung(codec: .bc1, fps: 30)
        }
        if let r = remembered, let i = list.firstIndex(of: r) {
            index = i
            lastDecision = "ouverture sur \(link.label), palier mémorisé"
        } else {
            index = list.firstIndex(of: wanted) ?? (list.count - 1)
            lastDecision = "ouverture sur \(link.label)"
        }
    }

    var current: Rung { pinned ?? rungs[index] }
    var isAutomatic: Bool { pinned == nil }

    /// Palier automatique qui tient depuis 30 s : bon candidat à mémoriser pour ce lien.
    var settledRung: Rung? { pinned == nil && good >= 30 ? rungs[index] : nil }

    /// Nouveau palier appliqué : on laisse passer la première image complète avant de juger.
    func noteRungChange() { warmup = max(warmup, 2) }

    /// Débit cible pour l'encodeur HEVC.
    var hevcBitrate: Int { Int(min(max(capacity * 0.3, 20e6), 60e6)) }

    // MARK: Mesures

    /// Bilan de la capture sur la fenêtre : images reçues, images sautées faute de débit, pixels modifiés.
    func noteCapture(frames: Int, dropped d: Int, dirtyPixels: Double) {
        captured += frames; dropped += d; dirtyPx += dirtyPixels
    }
    func noteSent(bytes: Int, rawBytes: Int) {
        sentBytes += bytes
        if rawBytes > 0 { lz4Ratio = lz4Ratio * 0.9 + (Double(bytes) / Double(rawBytes)) * 0.1 }
    }
    func noteAck(ms: Double, bytes: Int, viewerMs: Double = 0) {
        worstAckMs = max(worstAckMs, ms)
        worstViewerMs = max(worstViewerMs, viewerMs)
        // Une grosse image donne une mesure du débit réel du lien.
        if bytes > 256 * 1024, ms > 1 {
            let bps = Double(bytes) * 8 / (ms / 1000)
            if bps > capacity { capacity = capacity * 0.7 + bps * 0.3 }
        }
    }

    /// Débit nécessaire (bit/s) pour un palier, d'après le pic d'activité récent à l'écran.
    func demand(of r: Rung) -> Double {
        let peak = dirtyHistory.max() ?? 0
        let fpsFactor = r.fps >= 60 ? 1.0 : 0.5
        switch r.codec {
        case .bc7: return peak * 1.3 * 1.0 * lz4Ratio * 8 * fpsFactor
        case .bc1: return peak * 1.3 * 0.5 * lz4Ratio * 8 * fpsFactor
        case .hevc: return Double(hevcBitrate)
        }
    }

    // MARK: Décision (toutes les secondes)

    /// Renvoie le nouveau palier s'il faut en changer.
    func tick() -> Rung? {
        defer {
            captured = 0; dropped = 0; sentBytes = 0; dirtyPx = 0; worstAckMs = 0; worstViewerMs = 0
        }
        dirtyHistory.append(dirtyPx)
        if dirtyHistory.count > 20 { dirtyHistory.removeFirst() }
        if cooldown > 0 { cooldown -= 1 }
        if upBlocked > 0 { upBlocked -= 1 }
        if warmup > 0 {
            warmup -= 1
            return nil
        }

        // L'iMac lui-même a calé (affichage bloqué environ 1 s, cf. Viewer/Renderer.swift) : ce n'est
        // pas le câble, et descendre d'un palier n'y changerait rien. Cette seconde ne compte ni en bien
        // ni en mal, et la précédente (images accumulées sans réponse) est annulée. Trois secondes de
        // suite : l'iMac est vraiment débordé, le réglage normal reprend la main.
        let imacStall = worstViewerMs >= 700
        stallStreak = imacStall ? stallStreak + 1 : 0
        if imacStall && stallStreak < 3 {
            if bad > 0 { capacity = max(capacity, capacityBeforeBad) }
            bad = 0; good = 0
            note = String(format: "l'iMac a mis %.0f ms à afficher une image : seconde ignorée, palier conservé", worstViewerMs)
            return nil
        }

        let isBad = captured >= 6 && (dropped * 4 > captured || worstAckMs > 300)
        let isGood = dropped * 20 <= max(captured, 1) && worstAckMs < 150
        if isBad {
            if bad == 0 { capacityBeforeBad = capacity }
            bad += 1; good = 0
            // Le lien était saturé : ce qu'on a réussi à envoyer donne son débit réel.
            // Si presque rien n'est parti, une seconde lente isolée ne prouve rien (iMac occupé,
            // capture qui redémarre) : l'estimation ne baisse que doucement, 20 % par seconde lente,
            // ce qui suffit à suivre un lien vraiment dégradé sans s'effondrer sur un accident.
            let sent = Double(sentBytes) * 8
            capacity = sent > capacity * 0.25 ? max(sent * 1.1, 20e6) : max(capacity * 0.8, 20e6)
        } else if isGood {
            good += 1; bad = 0
            if good >= 60 { backoff = 15 }
        } else {
            bad = 0; good = 0
        }

        guard pinned == nil, cooldown == 0 else { return nil }

        if bad >= 2, index < rungs.count - 1 {
            index += 1
            lastDecision = String(format: "descente : %d/%d images sautées, aller-retour %.0f ms", dropped, captured, worstAckMs)
            upBlocked = backoff
            backoff = min(backoff * 2, 120)
            cooldown = 3; bad = 0; good = 0
            return rungs[index]
        }
        if good >= 5, upBlocked == 0, index > 0 {
            let up = rungs[index - 1]
            let need = demand(of: up)
            if need < capacity * 0.6 {
                index -= 1
                lastDecision = String(format: "montée : %@ demande %@ sur %@ disponibles",
                                      up.label, LinkInfo.format(need), LinkInfo.format(capacity))
                cooldown = 3; bad = 0; good = 0
                return rungs[index]
            }
        }
        return nil
    }

    /// Repart d'un palier donné (pin retiré, reconnexion…).
    func reset(to rung: Rung) {
        if let i = rungs.firstIndex(of: rung) { index = i }
        bad = 0; good = 0; cooldown = 2; warmup = 2
    }
}
