// Encodeurs « texture GPU » temps réel (BC7 et BC1) + diff par tuiles + LZ4.
//
// BC7 « mode 6 » : 1 sous-ensemble, endpoints RGBA 7 bits + p-bit, indices 4 bits.
//   1 octet par pixel. La meilleure qualité, pour Thunderbolt et Ethernet quand ça suit.
// BC1 (DXT1) : 2 couleurs RGB565 + indices 2 bits. 0,5 octet par pixel.
//   Deux fois moins de données que BC7, un peu moins fin sur les dégradés.
// Dans les deux cas, l'iMac n'a rien à décoder : son GPU lit les blocs directement.

import Foundation
import Metal
import CoreVideo
import Compression

private let kernelSource = """
#include <metal_stdlib>
using namespace metal;

constant uint W4[16] = {0,4,9,13,17,21,26,30,34,38,43,47,51,55,60,64};

static void loadBlock(texture2d<float, access::read> src, uint2 gid, thread float3 *px) {
    uint2 maxC = uint2(src.get_width() - 1, src.get_height() - 1);
    for (uint i = 0; i < 16; ++i) {
        uint2 c = min(gid * 4 + uint2(i & 3u, i >> 2u), maxC);
        px[i] = rint(src.read(c).rgb * 255.0);
    }
}

// Axe principal des 16 pixels (covariance + itération de puissance) -> deux extrémités.
static void principalEndpoints(thread float3 *px, thread float3 &e0, thread float3 &e1) {
    float3 mean = float3(0.0);
    for (uint i = 0; i < 16; ++i) mean += px[i];
    mean /= 16.0;

    float3 c0 = float3(0.0), c1 = float3(0.0), c2 = float3(0.0);
    for (uint i = 0; i < 16; ++i) {
        float3 d = px[i] - mean;
        c0 += d.x * d; c1 += d.y * d; c2 += d.z * d;
    }
    float total = c0.x + c1.y + c2.z;
    float3 axis = c0;
    if (c1.y > c0.x && c1.y >= c2.z) axis = c1;
    else if (c2.z > c0.x && c2.z > c1.y) axis = c2;
    for (int it = 0; it < 6; ++it) {
        float n = length(axis);
        if (n < 1e-6) break;
        axis /= n;
        axis = float3(dot(c0, axis), dot(c1, axis), dot(c2, axis));
    }

    float n = length(axis);
    if (n < 1e-6 || total < 1e-3) {
        e0 = mean; e1 = mean;
        return;
    }
    axis /= n;
    float tmin = 1e30, tmax = -1e30;
    for (uint i = 0; i < 16; ++i) {
        float t = dot(px[i] - mean, axis);
        tmin = min(tmin, t); tmax = max(tmax, t);
    }
    e0 = clamp(mean + axis * tmin, 0.0, 255.0);
    e1 = clamp(mean + axis * tmax, 0.0, 255.0);
}

static void putBits(thread uint *w, thread uint &pos, uint n, uint v) {
    for (uint i = 0; i < n; ++i) {
        uint p = pos + i;
        w[p >> 5] |= ((v >> i) & 1u) << (p & 31u);
    }
    pos += n;
}

static float3 quantizeEndpoint(float3 e, thread uint3 &q, thread uint &pbit) {
    float best = 1e30;
    float3 recon = float3(0.0);
    for (uint p = 0; p < 2; ++p) {
        float3 qq = clamp(rint((e - float(p)) * 0.5), 0.0, 127.0);
        float3 r = qq * 2.0 + float(p);
        float3 d = r - e;
        float err = dot(d, d);
        if (err < best) { best = err; q = uint3(qq); pbit = p; recon = r; }
    }
    return recon;
}

kernel void encodeBC7(texture2d<float, access::read> src [[texture(0)]],
                      device uint4 *dst [[buffer(0)]],
                      constant uint2 &blocks [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= blocks.x || gid.y >= blocks.y) return;
    float3 px[16];
    loadBlock(src, gid, px);
    float3 e0, e1;
    principalEndpoints(px, e0, e1);

    uint3 q0, q1; uint p0, p1;
    float3 r0 = quantizeEndpoint(e0, q0, p0);
    float3 r1 = quantizeEndpoint(e1, q1, p1);
    int3 r0i = int3(r0), r1i = int3(r1);

    uint idx[16];
    float3 dv = r1 - r0;
    float dd = dot(dv, dv);
    for (uint i = 0; i < 16; ++i) {
        if (dd < 1e-6) { idx[i] = 0; continue; }
        float t = dot(px[i] - r0, dv) / dd;
        int guess = int(clamp(rint(t * 15.0), 0.0, 15.0));
        float best = 1e30; int bi = guess;
        for (int c = guess - 1; c <= guess + 1; ++c) {
            if (c < 0 || c > 15) continue;
            int w = int(W4[c]);
            float3 col = float3(((64 - w) * r0i + w * r1i + 32) >> 6);
            float3 d = col - px[i];
            float e = dot(d, d);
            if (e < best) { best = e; bi = c; }
        }
        idx[i] = uint(bi);
    }

    // Le bit de poids fort de l'index du pixel 0 est implicite (0) : on inverse si besoin.
    if (idx[0] >= 8u) {
        uint3 tq = q0; q0 = q1; q1 = tq;
        uint tp = p0; p0 = p1; p1 = tp;
        for (uint i = 0; i < 16; ++i) idx[i] = 15u - idx[i];
    }

    uint w[4] = {0u, 0u, 0u, 0u};
    uint pos = 0;
    putBits(w, pos, 7, 1u << 6);               // mode 6
    putBits(w, pos, 7, q0.x); putBits(w, pos, 7, q1.x);
    putBits(w, pos, 7, q0.y); putBits(w, pos, 7, q1.y);
    putBits(w, pos, 7, q0.z); putBits(w, pos, 7, q1.z);
    putBits(w, pos, 7, 127u); putBits(w, pos, 7, 127u);   // alpha opaque
    putBits(w, pos, 1, p0);   putBits(w, pos, 1, p1);
    putBits(w, pos, 3, idx[0]);
    for (uint i = 1; i < 16; ++i) putBits(w, pos, 4, idx[i]);

    dst[gid.y * blocks.x + gid.x] = uint4(w[0], w[1], w[2], w[3]);
}

static uint pack565(float3 c) {
    uint r = uint(clamp(rint(c.x * (31.0 / 255.0)), 0.0, 31.0));
    uint g = uint(clamp(rint(c.y * (63.0 / 255.0)), 0.0, 63.0));
    uint b = uint(clamp(rint(c.z * (31.0 / 255.0)), 0.0, 31.0));
    return (r << 11) | (g << 5) | b;
}

static float3 unpack565(uint c) {
    uint r = (c >> 11) & 31u, g = (c >> 5) & 63u, b = c & 31u;
    return float3(float((r << 3) | (r >> 2)), float((g << 2) | (g >> 4)), float((b << 3) | (b >> 2)));
}

kernel void encodeBC1(texture2d<float, access::read> src [[texture(0)]],
                      device uint2 *dst [[buffer(0)]],
                      constant uint2 &blocks [[buffer(1)]],
                      uint2 gid [[thread_position_in_grid]])
{
    if (gid.x >= blocks.x || gid.y >= blocks.y) return;
    float3 px[16];
    loadBlock(src, gid, px);
    float3 e0, e1;
    principalEndpoints(px, e0, e1);

    // Mode 4 couleurs : il faut color0 > color1 (sinon le GPU passe en mode 3 couleurs + transparent).
    uint c0 = pack565(e1);
    uint c1 = pack565(e0);
    if (c0 < c1) { uint t = c0; c0 = c1; c1 = t; }

    uint indices = 0u;
    if (c0 != c1) {
        float3 a = unpack565(c0), b = unpack565(c1);
        float3 pal[4] = { a, b, (2.0 * a + b) / 3.0, (a + 2.0 * b) / 3.0 };
        for (uint i = 0; i < 16; ++i) {
            float best = 1e30; uint bi = 0u;
            for (uint k = 0; k < 4; ++k) {
                float3 d = pal[k] - px[i];
                float e = dot(d, d);
                if (e < best) { best = e; bi = k; }
            }
            indices |= bi << (2u * i);
        }
    }
    dst[gid.y * blocks.x + gid.x] = uint2(c0 | (c1 << 16), indices);
}
"""

/// Encode une image BGRA (IOSurface de ScreenCaptureKit) en blocs BC7 ou BC1 dans un buffer partagé.
final class BlockEncoder {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let bc7Pipeline: MTLComputePipelineState
    private let bc1Pipeline: MTLComputePipelineState
    private var textureCache: CVMetalTextureCache?
    private var output: MTLBuffer?

    private(set) var codec: Codec = .bc7
    private(set) var texWidth = 0, texHeight = 0
    private(set) var lastGPUms: Double = 0
    var blocksWide: Int { texWidth / 4 }
    var blocksHigh: Int { texHeight / 4 }
    var bytesPerBlock: Int { codec.bytesPerBlock }
    var byteCount: Int { blocksWide * blocksHigh * bytesPerBlock }

    init() throws {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue() else {
            throw NSError(domain: "iMacLink", code: 1, userInfo: [NSLocalizedDescriptionKey: "Pas de GPU Metal"])
        }
        device = dev
        queue = q
        let lib = try dev.makeLibrary(source: kernelSource, options: nil)
        guard let f7 = lib.makeFunction(name: "encodeBC7"), let f1 = lib.makeFunction(name: "encodeBC1") else {
            throw NSError(domain: "iMacLink", code: 2, userInfo: [NSLocalizedDescriptionKey: "Kernels BC introuvables"])
        }
        bc7Pipeline = try dev.makeComputePipelineState(function: f7)
        bc1Pipeline = try dev.makeComputePipelineState(function: f1)
        CVMetalTextureCacheCreate(nil, nil, dev, nil, &textureCache)
    }

    /// Encode l'image et renvoie un pointeur sur les blocs (rangés ligne de blocs par ligne de blocs).
    func encode(_ pixelBuffer: CVPixelBuffer, codec newCodec: Codec) -> UnsafeRawPointer? {
        guard newCodec.isBlock, let cache = textureCache else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let tw = Link.roundUp(w, Link.tilePixels), th = Link.roundUp(h, Link.tilePixels)
        codec = newCodec
        if tw != texWidth || th != texHeight || output == nil {
            texWidth = tw; texHeight = th
            // Taille BC7 (la plus grande) : pas de réallocation quand on change de codec.
            output = device.makeBuffer(length: (tw / 4) * (th / 4) * 16, options: .storageModeShared)
        }

        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard let cvTex = cvTex, let tex = CVMetalTextureGetTexture(cvTex),
              let out = output,
              let cb = queue.makeCommandBuffer(),
              let enc = cb.makeComputeCommandEncoder() else { return nil }

        let t0 = CFAbsoluteTimeGetCurrent()
        var blocks = SIMD2<UInt32>(UInt32(blocksWide), UInt32(blocksHigh))
        enc.setComputePipelineState(newCodec == .bc1 ? bc1Pipeline : bc7Pipeline)
        enc.setTexture(tex, index: 0)
        enc.setBuffer(out, offset: 0, index: 0)
        enc.setBytes(&blocks, length: MemoryLayout<SIMD2<UInt32>>.size, index: 1)
        let tg = MTLSize(width: 8, height: 8, depth: 1)
        let groups = MTLSize(width: (blocksWide + 7) / 8, height: (blocksHigh + 7) / 8, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: tg)
        enc.endEncoding()
        cb.commit()
        cb.waitUntilCompleted()
        lastGPUms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        withExtendedLifetime(cvTex) {}
        CVMetalTextureCacheFlush(cache, 0)
        return UnsafeRawPointer(out.contents())
    }
}

struct FramePayload {
    let data: Data
    let tiles: Int
    let rawBytes: Int     // avant LZ4
}

/// Compare la nouvelle image avec ce que l'iMac affiche déjà, et emballe les tuiles modifiées.
final class TileDiffer {
    private var reference: UnsafeMutableRawPointer?
    private var refBytes = 0
    private var bpb = 0
    private var tilesX = 0, tilesY = 0, blocksWide = 0
    private var dirty: UnsafeMutablePointer<Bool>?
    var forceFull = true
    var useLZ4 = true

    func reset() { forceFull = true }

    /// Renvoie le payload d'un message `.frame` (nil si rien n'a changé).
    func makeFramePayload(blocks: UnsafeRawPointer, encoder: BlockEncoder, frameId: UInt32) -> FramePayload? {
        let bytes = encoder.byteCount
        let blockSize = encoder.bytesPerBlock
        if bytes != refBytes || blockSize != bpb {
            reference?.deallocate(); dirty?.deallocate()
            reference = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
            refBytes = bytes
            bpb = blockSize
            tilesX = encoder.texWidth / Link.tilePixels
            tilesY = encoder.texHeight / Link.tilePixels
            blocksWide = encoder.blocksWide
            dirty = UnsafeMutablePointer<Bool>.allocate(capacity: tilesX * tilesY)
            forceFull = true
        }
        guard let ref = reference, let dirty = dirty else { return nil }
        let full = forceFull
        forceFull = false
        let tx = tilesX, ty = tilesY, bw = blocksWide
        let rowBytes = Link.tileRowBytes(blockSize)
        let tileBytes = Link.tileBytes(blockSize)

        // 1) Diff + mise à jour de la référence, une ligne de tuiles par thread.
        DispatchQueue.concurrentPerform(iterations: ty) { row in
            for col in 0..<tx {
                var changed = full
                for r in 0..<Link.blocksPerTile {
                    let off = ((row * Link.blocksPerTile + r) * bw + col * Link.blocksPerTile) * blockSize
                    if changed || memcmp(blocks + off, ref + off, rowBytes) != 0 {
                        changed = true
                        memcpy(ref + off, blocks + off, rowBytes)
                    }
                }
                dirty[row * tx + col] = changed
            }
        }

        var list: [Int] = []
        for i in 0..<(tx * ty) where dirty[i] { list.append(i) }
        if list.isEmpty { return nil }

        // 2) Regroupe chaque tuile (16 lignes) et compresse en LZ4 en parallèle.
        let n = list.count
        let slots = UnsafeMutableRawPointer.allocate(byteCount: n * tileBytes, alignment: 16)
        let lengths = UnsafeMutablePointer<Int>.allocate(capacity: n)
        defer { slots.deallocate(); lengths.deallocate() }
        let lz4 = useLZ4
        let workers = min(n, max(1, ProcessInfo.processInfo.activeProcessorCount))
        list.withUnsafeBufferPointer { tiles in
            DispatchQueue.concurrentPerform(iterations: workers) { wkr in
                let gather = UnsafeMutableRawPointer.allocate(byteCount: tileBytes, alignment: 16)
                let scratchSize = compression_encode_scratch_buffer_size(COMPRESSION_LZ4)
                let scratch = UnsafeMutableRawPointer.allocate(byteCount: max(scratchSize, 1), alignment: 16)
                defer { gather.deallocate(); scratch.deallocate() }
                var k = wkr
                while k < n {
                    let t = tiles[k], row = t / tx, col = t % tx
                    for r in 0..<Link.blocksPerTile {
                        let off = ((row * Link.blocksPerTile + r) * bw + col * Link.blocksPerTile) * blockSize
                        memcpy(gather + r * rowBytes, ref + off, rowBytes)
                    }
                    let slot = slots + k * tileBytes
                    var len = 0
                    if lz4 {
                        len = compression_encode_buffer(
                            slot.assumingMemoryBound(to: UInt8.self), tileBytes - 1,
                            gather.assumingMemoryBound(to: UInt8.self), tileBytes,
                            scratch, COMPRESSION_LZ4)
                    }
                    if len == 0 { // incompressible (ou LZ4 désactivé) -> brut
                        memcpy(slot, gather, tileBytes)
                        len = tileBytes
                    }
                    lengths[k] = len
                    k += workers
                }
            }
        }

        // 3) Payload : [frameId][nbTuiles] puis pour chaque tuile [tx u16][ty u16][len u32][octets]
        var total = 8
        for k in 0..<n { total += 8 + lengths[k] }
        var w = ByteWriter(capacity: total)
        w.u32(frameId)
        w.u32(UInt32(n))
        for k in 0..<n {
            let t = list[k]
            w.u16(UInt16(t % tx)); w.u16(UInt16(t / tx))
            w.u32(UInt32(lengths[k]))
            w.bytes(UnsafeRawPointer(slots + k * tileBytes), lengths[k])
        }
        return FramePayload(data: w.data, tiles: n, rawBytes: n * tileBytes)
    }
}
