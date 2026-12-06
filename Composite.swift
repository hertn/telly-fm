// Puts a ready-made overlay (strip, tag) over a decoded video frame on the GPU, straight from the decoder's
// 4:2:0 picture into the encoder's: one small Metal pass per frame. Core Image did the same work at about twice
// the CPU (a 1080p fireplace: ~12.5% vs ~7% on an M4, measured 2026-12-06). Where the overlay is fully clear the
// video's own pixels are copied as they are.
import CoreVideo
import Foundation
import Metal

final class Compositor {
    static let shared = Compositor()
    private let queue: MTLCommandQueue, pipe: MTLComputePipelineState, cache: CVMetalTextureCache

    private init?() {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue(),
              let lib = try? dev.makeLibrary(source: Compositor.shader, options: nil), let fn = lib.makeFunction(name: "comp"),
              let p = try? dev.makeComputePipelineState(function: fn) else { log("compositor unavailable: video falls back to Core Image"); return nil }
        var c: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, dev, nil, &c) == kCVReturnSuccess, let cache = c else { return nil }
        queue = q; pipe = p; self.cache = cache
    }

    /// true if `video` is a picture this can take as it is: the output size, 4:2:0 video range, BT.709
    static func fits(_ px: CVPixelBuffer) -> Bool {
        CVPixelBufferGetPixelFormatType(px) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            && CVPixelBufferGetWidth(px) == videoW && CVPixelBufferGetHeight(px) == videoH
            && (CVBufferCopyAttachment(px, kCVImageBufferYCbCrMatrixKey, nil) as? String).map { $0 == (kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String) } ?? true
    }

    private func tex(_ px: CVPixelBuffer, _ plane: Int, _ f: MTLPixelFormat) -> CVMetalTexture? {
        var t: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, px, nil, f, CVPixelBufferGetWidthOfPlane(px, plane), CVPixelBufferGetHeightOfPlane(px, plane), plane, &t)
        return t
    }

    /// `video` with `overlay` (BGRA, premultiplied, sRGB values) on top, written into `out` (same format as `video`)
    func compose(video: CVPixelBuffer, overlay: CVPixelBuffer, into out: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(out) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              let yi = tex(video, 0, .r8Unorm), let ci = tex(video, 1, .rg8Unorm), let ov = tex(overlay, 0, .bgra8Unorm),
              let yo = tex(out, 0, .r8Unorm), let co = tex(out, 1, .rg8Unorm),
              let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return false }
        enc.setComputePipelineState(pipe)
        for (i, t) in [yi, ci, ov, yo, co].enumerated() { enc.setTexture(CVMetalTextureGetTexture(t), index: i) }
        let w = videoW / 2, h = videoH / 2, g = MTLSize(width: 16, height: 16, depth: 1)
        enc.dispatchThreadgroups(MTLSize(width: (w + 15) / 16, height: (h + 15) / 16, depth: 1), threadsPerThreadgroup: g)
        enc.endEncoding()
        cb.commit(); cb.waitUntilCompleted()   // the encoder reads `out` right after
        CVMetalTextureCacheFlush(cache, 0)      // drop textures of buffers no longer in use (long video sessions)
        return cb.status == .completed
    }

    // one thread per 2x2 block (one chroma sample); BT.709 video range both ways, blended in gamma space like Core Image
    // with an sRGB working space did
    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void comp(texture2d<float, access::read> yIn [[texture(0)]], texture2d<float, access::read> cIn [[texture(1)]],
                     texture2d<float, access::read> ov [[texture(2)]],
                     texture2d<float, access::write> yOut [[texture(3)]], texture2d<float, access::write> cOut [[texture(4)]],
                     uint2 g [[thread_position_in_grid]]) {
        if (g.x >= cIn.get_width() || g.y >= cIn.get_height()) return;
        float2 c = cIn.read(g).rg;
        float yv[4]; float4 o[4]; float amax = 0;
        for (int i = 0; i < 4; i++) {
            uint2 p = g * 2 + uint2(i & 1, i >> 1);
            yv[i] = yIn.read(p).r; o[i] = ov.read(p); amax = max(amax, o[i].a);
        }
        if (amax == 0) {
            for (int i = 0; i < 4; i++) yOut.write(float4(yv[i]), g * 2 + uint2(i & 1, i >> 1));
            cOut.write(float4(c, 0, 1), g);
            return;
        }
        float cb = (c.r * 255 - 128) / 224, cr = (c.g * 255 - 128) / 224, sb = 0, sr = 0;
        for (int i = 0; i < 4; i++) {
            float Y = (yv[i] * 255 - 16) / 219;
            float3 rgb = float3(Y + 1.5748 * cr, Y - 0.1873 * cb - 0.4681 * cr, Y + 1.8556 * cb);
            rgb = o[i].rgb + rgb * (1 - o[i].a);
            float Yo = dot(rgb, float3(0.2126, 0.7152, 0.0722));
            sb += (rgb.b - Yo) / 1.8556; sr += (rgb.r - Yo) / 1.5748;
            yOut.write(float4(clamp((Yo * 219 + 16) / 255, 0.0, 1.0)), g * 2 + uint2(i & 1, i >> 1));
        }
        cOut.write(float4(clamp((sb / 4 * 224 + 128) / 255, 0.0, 1.0), clamp((sr / 4 * 224 + 128) / 255, 0.0, 1.0), 0, 1), g);
    }
    """
}
