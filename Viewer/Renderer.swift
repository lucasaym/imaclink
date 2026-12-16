// Rendu côté iMac.
// - BC7/BC1 : les tuiles reçues sont copiées telles quelles dans une texture compressée.
//   Aucun décodeur : c'est le GPU qui décompresse les blocs pendant l'échantillonnage.
// - HEVC : l'image décodée par VideoToolbox est affichée directement (texture Metal sans copie).

import Foundation
import Metal
import QuartzCore
import CoreGraphics
import Compression
import CoreVideo

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct VOut { float4 pos [[position]]; float2 uv; };

vertex VOut vmain(uint vid [[vertex_id]], constant float2 &uvScale [[buffer(0)]]) {
    float2 p = float2(float((vid << 1) & 2u), float(vid & 2u));
    VOut o;
    o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
    o.uv = float2(p.x, 1.0 - p.y) * uvScale;
    return o;
}

fragment float4 fmain(VOut in [[stage_in]],
                      texture2d<float> tex [[texture(0)]],
                      constant uint &useLinear [[buffer(0)]]) {
    constexpr sampler sn(filter::nearest, address::clamp_to_edge);
    constexpr sampler sl(filter::linear, address::clamp_to_edge);
    float3 c = useLinear != 0u ? tex.sample(sl, in.uv).rgb : tex.sample(sn, in.uv).rgb;
    return float4(c, 1.0);
}
"""

final class Renderer {
    let device: MTLDevice
    let layer: CAMetalLayer
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var textureCache: CVMetalTextureCache?

    private(set) var codec: Codec = .bc7
    private var texture: MTLTexture?               // BC7 / BC1
    private var videoTexture: CVMetalTexture?      // HEVC
    private var frameBuffer: UnsafeMutableRawPointer?
    private var contentW = 0, contentH = 0, texW = 0, texH = 0
    private var tilesX = 0, tilesY = 0
    private var bandDirty: [Bool] = []
    private var lastCommand: MTLCommandBuffer?
    private(set) var configured = false

    // Surfaces d'affichage (drawables) confiées à macOS et pas encore affichées.
    // nextDrawable() attend jusqu'à 1 s quand aucune n'est libre (WindowServer qui n'affiche plus
    // pendant un moment). Avant la 0.5.1, toute la file de rendu calait alors 1 s : plus d'accusés
    // de réception, et le Mac prenait ça pour un câble saturé (descentes en BC1 « aller-retour
    // ~1030 ms »). Désormais, si les surfaces sont prises, on ne demande rien : la texture reste
    // à jour, l'accusé part tout de suite, et l'image est dessinée dès qu'une surface se libère.
    private let presentLock = NSLock()
    private var pendingPresents = 0
    private var lastPresentProgress: CFAbsoluteTime = 0
    private var lastBlindTry: CFAbsoluteTime = 0
    private var blindTry = false                  // file de rendu
    /// Dernier état pas encore dessiné (file de rendu uniquement).
    private(set) var redrawPending = false
    private var retryScheduled = false
    /// La file de rendu, pour redessiner quand une surface se libère.
    var renderQueue: DispatchQueue?
    private var stall = StallLog()

    init(layer: CAMetalLayer) throws {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else {
            throw NSError(domain: "iMacLink", code: 1, userInfo: [NSLocalizedDescriptionKey: "Pas de GPU Metal"])
        }
        device = dev
        queue = q
        self.layer = layer
        layer.device = dev
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3       // une surface à l'écran, au plus deux en attente
        layer.displaySyncEnabled = true
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = true

        let lib = try dev.makeLibrary(source: shaderSource, options: nil)
        let pd = MTLRenderPipelineDescriptor()
        pd.vertexFunction = lib.makeFunction(name: "vmain")
        pd.fragmentFunction = lib.makeFunction(name: "fmain")
        pd.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try dev.makeRenderPipelineState(descriptor: pd)
        CVMetalTextureCacheCreate(nil, nil, dev, nil, &textureCache)
    }

    /// Sur la queue de rendu.
    func configure(codec newCodec: Codec, contentW cw: Int, contentH ch: Int, texW tw: Int, texH th: Int) {
        lastCommand?.waitUntilCompleted()
        codec = newCodec
        contentW = cw; contentH = ch; texW = tw; texH = th
        frameBuffer?.deallocate()
        frameBuffer = nil
        texture = nil
        videoTexture = nil
        configured = true

        guard newCodec.isBlock else { return }
        tilesX = tw / Link.tilePixels
        tilesY = th / Link.tilePixels
        bandDirty = Array(repeating: false, count: tilesY)

        let bytes = (tw / 4) * (th / 4) * newCodec.bytesPerBlock
        let fb = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
        memset(fb, 0, bytes)
        frameBuffer = fb

        let format: MTLPixelFormat = newCodec == .bc1 ? .bc1_rgba : .bc7_rgbaUnorm
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: tw, height: th, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .managed
        texture = device.makeTexture(descriptor: d)
    }

    /// Message `.frame` (BC7/BC1) : décode les tuiles dans la copie CPU, puis met à jour la texture.
    /// Renvoie le nombre de tuiles appliquées (nil si non configuré ou message invalide).
    func applyFrame(_ body: Data) -> Int? {
        guard codec.isBlock, let fb = frameBuffer, let tex = texture, body.count >= 8 else { return nil }
        let bpb = codec.bytesPerBlock
        let tileBytes = Link.tileBytes(bpb)
        let rowBytesTile = Link.tileRowBytes(bpb)
        let count = Int(body.u32(at: 4))
        let bw = texW / 4
        let tx = tilesX, ty = tilesY

        var entries: [(tx: Int, ty: Int, off: Int, len: Int)] = []
        entries.reserveCapacity(count)
        var off = 8
        for _ in 0..<count {
            guard off + 8 <= body.count else { return nil }
            let x = Int(body.u16(at: off)), y = Int(body.u16(at: off + 2)), len = Int(body.u32(at: off + 4))
            off += 8
            guard x < tx, y < ty, len > 0, len <= tileBytes, off + len <= body.count else { return nil }
            entries.append((x, y, off, len))
            off += len
        }

        body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            let workers = min(entries.count, max(1, ProcessInfo.processInfo.activeProcessorCount))
            if workers == 0 { return }
            entries.withUnsafeBufferPointer { ents in
                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    let tmp = UnsafeMutableRawPointer.allocate(byteCount: tileBytes, alignment: 16)
                    defer { tmp.deallocate() }
                    var k = w
                    while k < ents.count {
                        let e = ents[k]
                        k += workers
                        var src = base + e.off
                        if e.len < tileBytes { // LZ4
                            let got = compression_decode_buffer(
                                tmp.assumingMemoryBound(to: UInt8.self), tileBytes,
                                (base + e.off).assumingMemoryBound(to: UInt8.self), e.len,
                                nil, COMPRESSION_LZ4)
                            if got != tileBytes { continue }
                            src = UnsafeRawPointer(tmp)
                        }
                        for r in 0..<Link.blocksPerTile {
                            let dst = ((e.ty * Link.blocksPerTile + r) * bw + e.tx * Link.blocksPerTile) * bpb
                            memcpy(fb + dst, src + r * rowBytesTile, rowBytesTile)
                        }
                    }
                }
            }
        }
        for e in entries { bandDirty[e.ty] = true }

        // On attend que le GPU ait fini de lire la texture avant de la modifier (pas de déchirure).
        lastCommand?.waitUntilCompleted()
        let rowBytes = bw * bpb
        for band in 0..<ty where bandDirty[band] {
            bandDirty[band] = false
            let region = MTLRegionMake2D(0, band * Link.tilePixels, texW, Link.tilePixels)
            tex.replace(region: region, mipmapLevel: 0,
                        withBytes: fb + band * Link.blocksPerTile * rowBytes,
                        bytesPerRow: rowBytes)
        }
        return entries.count
    }

    /// Image HEVC décodée (BGRA, compatible Metal).
    func setVideoFrame(_ pixelBuffer: CVPixelBuffer) -> Bool {
        guard codec == .hevc, let cache = textureCache else { return false }
        let w = CVPixelBufferGetWidth(pixelBuffer), h = CVPixelBufferGetHeight(pixelBuffer)
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard let t = cvTex else { return false }
        videoTexture = t
        contentW = w; contentH = h; texW = w; texH = h
        return true
    }

    func draw(completion: @escaping () -> Void) {
        let keepVideo = videoTexture
        let tex: MTLTexture?
        if codec == .hevc {
            tex = keepVideo.flatMap { CVMetalTextureGetTexture($0) }
        } else {
            tex = texture
        }
        guard let t = tex, texW > 0, texH > 0 else { completion(); return }
        let state = surfaceState()
        guard state.available else {
            deferDraw()
            // Différer une image pendant une vidéo est normal ; on ne note que les vrais blocages.
            if state.stalledMs > 250 { stall.noteDeferred(stalledMs: state.stalledMs) }
            completion(); return
        }
        let w0 = CFAbsoluteTimeGetCurrent()
        let next = layer.nextDrawable()
        let waitMs = (CFAbsoluteTimeGetCurrent() - w0) * 1000
        if waitMs > 100 { stall.noteWait(waitMs) }
        guard let drawable = next, let cb = queue.makeCommandBuffer() else { blindTry = false; deferDraw(); completion(); return }
        if blindTry {
            // Une surface était libre malgré le compteur : il avait perdu des « affichée ». On repart à zéro.
            blindTry = false
            presentLock.lock(); pendingPresents = 0; presentLock.unlock()
        }
        redrawPending = false
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = drawable.texture
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { completion(); return }

        var uvScale = SIMD2<Float>(Float(contentW) / Float(texW), Float(contentH) / Float(texH))
        let ds = layer.drawableSize
        var useLinear: UInt32 = (Int(ds.width) == contentW && Int(ds.height) == contentH) ? 0 : 1
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&uvScale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
        enc.setFragmentTexture(t, index: 0)
        enc.setFragmentBytes(&useLinear, length: MemoryLayout<UInt32>.size, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        track(drawable, cb)
        cb.present(drawable)
        cb.addCompletedHandler { _ in
            withExtendedLifetime(keepVideo) {}
            completion()
        }
        cb.commit()
        lastCommand = cb
    }

    // MARK: Surfaces d'affichage

    /// `available` : demander une surface ne risque pas de bloquer la file de rendu.
    /// `stalledMs` : temps écoulé depuis le dernier affichage quand les surfaces sont toutes prises.
    private func surfaceState() -> (available: Bool, stalledMs: Double) {
        presentLock.lock(); defer { presentLock.unlock() }
        if pendingPresents < layer.maximumDrawableCount - 1 { return (true, 0) }
        let now = CFAbsoluteTimeGetCurrent()
        let stalled = (now - lastPresentProgress) * 1000
        // Plus rien d'affiché depuis 1,5 s : peut-être un « affichée » perdu. Un seul essai toutes les
        // 2 s (il peut attendre 1 s si l'affichage est vraiment arrêté, par exemple écran en veille).
        if stalled > 1500 && now - lastBlindTry > 2 {
            lastBlindTry = now
            blindTry = true
            return (true, stalled)
        }
        return (false, stalled)
    }

    private func track(_ drawable: CAMetalDrawable, _ cb: MTLCommandBuffer) {
        presentLock.lock()
        if pendingPresents == 0 { lastPresentProgress = CFAbsoluteTimeGetCurrent() }
        pendingPresents += 1
        presentLock.unlock()
        if #available(macOS 10.15.4, *) {
            drawable.addPresentedHandler { [weak self] _ in self?.presented() }
        } else {
            cb.addCompletedHandler { [weak self] _ in self?.presented() }
        }
    }

    /// Une surface vient d'être affichée (ou abandonnée) : si une image attend, on la dessine.
    private func presented() {
        presentLock.lock()
        pendingPresents = max(0, pendingPresents - 1)
        lastPresentProgress = CFAbsoluteTimeGetCurrent()
        presentLock.unlock()
        renderQueue?.async { [weak self] in
            guard let self = self, self.redrawPending else { return }
            self.draw {}
        }
    }

    /// L'image n'a pas pu être dessinée maintenant : nouvel essai au plus tard dans 250 ms,
    /// même si aucune surface ne se libère et qu'aucune image n'arrive (écran fixe).
    private func deferDraw() {
        redrawPending = true
        presentLock.lock()
        let sinceProgress = CFAbsoluteTimeGetCurrent() - lastPresentProgress
        presentLock.unlock()
        // Affichage arrêté depuis longtemps (écran en veille) : on attend la prochaine image ou le
        // prochain « affichée » au lieu de réessayer sans fin.
        guard sinceProgress < 3, !retryScheduled, let q = renderQueue else { return }
        retryScheduled = true
        q.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
            self.retryScheduled = false
            if self.redrawPending { self.draw {} }
        }
    }

    /// Écran noir (déconnexion).
    func clear() {
        configured = false
        videoTexture = nil
        redrawPending = false
        guard surfaceState().available, let drawable = layer.nextDrawable(), let cb = queue.makeCommandBuffer() else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = drawable.texture
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rp.colorAttachments[0].storeAction = .store
        cb.makeRenderCommandEncoder(descriptor: rp)?.endEncoding()
        track(drawable, cb)
        cb.present(drawable)
        cb.commit()
        lastCommand = cb
        if let c = textureCache { CVMetalTextureCacheFlush(c, 0) }
    }
}

/// Journal des attentes de surface, au plus une ligne toutes les 10 s.
private struct StallLog {
    private var waits = 0, deferred = 0
    private var worstMs = 0.0
    private var lastLog: CFAbsoluteTime = 0

    mutating func noteWait(_ ms: Double) { waits += 1; worstMs = max(worstMs, ms); flush() }
    mutating func noteDeferred(stalledMs: Double) { deferred += 1; worstMs = max(worstMs, stalledMs); flush() }

    private mutating func flush() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastLog >= 10 else { return }
        let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        log(String(format: "affichage bloqué par macOS : %d attente(s) de surface, %d image(s) dessinée(s) plus tard, pire %.0f ms%@",
                   waits, deferred, worstMs, asleep ? " — écran de l'iMac en veille" : ""))
        waits = 0; deferred = 0; worstMs = 0; lastLog = now
    }
}
