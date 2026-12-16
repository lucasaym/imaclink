// Le curseur n'est PAS dans la vidéo : on envoie sa position (250 Hz, hors de la file vidéo)
// et sa forme, et le Viewer déplace le vrai curseur de l'iMac -> aucune latence perçue sur la souris.

import AppKit

final class CursorTracker {
    private let displayID: CGDirectDisplayID
    private let send: (MsgType, Data) -> Void
    private let queue = DispatchQueue(label: "imaclink.cursor", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var shapeTimer: Timer?

    // queue uniquement
    private var lastX: CGFloat = -1, lastY: CGFloat = -1
    private var lastVisible: Bool?
    // main uniquement
    private var lastSignature: UInt64 = 0
    private let pointerOnViewer = Locked(false)

    init(displayID: CGDirectDisplayID, send: @escaping (MsgType, Data) -> Void) {
        self.displayID = displayID
        self.send = send
    }

    func start() {
        stop()
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: .microseconds(4000), leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t

        let s = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in self?.checkShape() }
        RunLoop.main.add(s, forMode: .common)
        shapeTimer = s
    }

    func stop() {
        timer?.cancel(); timer = nil
        shapeTimer?.invalidate(); shapeTimer = nil
    }

    /// Renvoie forme et position au prochain tour (reconnexion, réveil de l'écran).
    func resend() {
        queue.async { self.lastVisible = nil }
        DispatchQueue.main.async { self.lastSignature = 0 }
    }

    private func poll() {
        guard let loc = CGEvent(source: nil)?.location else { return }
        let b = CGDisplayBounds(displayID)
        guard b.width > 0, b.height > 0 else { return }
        let visible = b.contains(loc)
        let nx = (loc.x - b.minX) / b.width
        let ny = (loc.y - b.minY) / b.height
        pointerOnViewer.set(visible)

        if visible != lastVisible || (visible && (abs(nx - lastX) > 1e-6 || abs(ny - lastY) > 1e-6)) {
            lastVisible = visible; lastX = nx; lastY = ny
            var w = ByteWriter(capacity: 12)
            w.f32(Float(nx)); w.f32(Float(ny)); w.u32(visible ? 1 : 0)
            send(.cursorPos, w.data)
        }
    }

    private func checkShape() {
        guard pointerOnViewer.get(), let cursor = NSCursor.currentSystem else { return }
        let img = cursor.image
        guard let tiff = img.tiffRepresentation else { return }
        let sig = fnv1a(tiff) ^ UInt64(cursor.hotSpot.x * 977 + cursor.hotSpot.y * 31)
        if sig == lastSignature { return }
        lastSignature = sig

        // Garde la représentation la plus définie (Retina).
        let reps = NSBitmapImageRep.imageReps(with: tiff).compactMap { $0 as? NSBitmapImageRep }
        guard let best = reps.max(by: { $0.pixelsWide < $1.pixelsWide }),
              let png = best.representation(using: .png, properties: [:]) else { return }

        var w = ByteWriter(capacity: png.count + 16)
        w.f32(Float(img.size.width)); w.f32(Float(img.size.height))
        w.f32(Float(cursor.hotSpot.x)); w.f32(Float(cursor.hotSpot.y))
        w.bytes(png)
        send(.cursorImage, w.data)
    }

    private func fnv1a(_ d: Data) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        d.withUnsafeBytes { raw in
            for b in raw { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        }
        return h
    }
}
