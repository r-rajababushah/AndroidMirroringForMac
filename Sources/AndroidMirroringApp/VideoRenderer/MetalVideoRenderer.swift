import CoreVideo
import Foundation
import Metal
import MetalKit
import MirroringCore

/// Zero-copy CVPixelBuffer (NV12 BiPlanar YCbCr) Metal renderer optimized for Intel Iris Plus & AMD GPUs.
public final class MetalVideoRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private let samplerState: MTLSamplerState
    private var textureCache: CVMetalTextureCache?

    private let frameLock = NSLock()
    private var pendingPixelBuffer: CVPixelBuffer?
    private var videoAspectSize: CGSize = CGSize(width: 1080, height: 2400)
    private var hasReceivedFrame = false

    public init?(metalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device = metalDevice,
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue

        let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 texCoord;
        };

        vertex VertexOut yuvVertex(uint vid [[vertex_id]], constant float2 *scale [[buffer(0)]]) {
            const float2 positions[4] = {
                float2(-1.0, -1.0),
                float2( 1.0, -1.0),
                float2(-1.0,  1.0),
                float2( 1.0,  1.0)
            };
            const float2 texCoords[4] = {
                float2(0.0, 1.0),
                float2(1.0, 1.0),
                float2(0.0, 0.0),
                float2(1.0, 0.0)
            };
            VertexOut out;
            out.position = float4(positions[vid] * scale[0], 0.0, 1.0);
            out.texCoord = texCoords[vid];
            return out;
        }

        fragment float4 yuvFragment(
            VertexOut in [[stage_in]],
            texture2d<float> yTexture [[texture(0)]],
            texture2d<float> uvTexture [[texture(1)]],
            sampler linearSampler [[sampler(0)]]
        ) {
            float y = yTexture.sample(linearSampler, in.texCoord).r;
            float2 uv = uvTexture.sample(linearSampler, in.texCoord).rg;
            // BT.709 video-range YUV -> RGB
            float yAdj = 1.16438356 * (y - (16.0 / 255.0));
            float u = uv.x - 0.5;
            float v = uv.y - 0.5;
            float r = yAdj + 1.79274107 * v;
            float g = yAdj - 0.21324861 * u - 0.53290933 * v;
            float b = yAdj + 2.11240179 * u;
            return float4(saturate(float3(r, g, b)), 1.0);
        }
        """

        guard let library = try? device.makeLibrary(source: shaderSource, options: nil),
              let vertexFn = library.makeFunction(name: "yuvVertex"),
              let fragmentFn = library.makeFunction(name: "yuvFragment") else {
            return nil
        }

        let pipelineDesc = MTLRenderPipelineDescriptor()
        pipelineDesc.vertexFunction = vertexFn
        pipelineDesc.fragmentFunction = fragmentFn
        pipelineDesc.colorAttachments[0].pixelFormat = .bgra8Unorm

        guard let pipeline = try? device.makeRenderPipelineState(descriptor: pipelineDesc) else {
            return nil
        }
        self.pipelineState = pipeline

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.sAddressMode = .clampToEdge
        samplerDesc.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: samplerDesc) else {
            return nil
        }
        self.samplerState = sampler

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        self.textureCache = cache

        super.init()
    }

    @MainActor
    public func configure(mtkView: MTKView) {
        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.framebufferOnly = true
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.clearColor = MTLClearColor(red: 0.04, green: 0.04, blue: 0.05, alpha: 1.0)
        mtkView.delegate = self
    }

    public func enqueueFrame(_ pixelBuffer: CVPixelBuffer, in view: MTKView?) {
        frameLock.lock()
        pendingPixelBuffer = pixelBuffer
        videoAspectSize = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        hasReceivedFrame = true
        frameLock.unlock()

        if let view {
            DispatchQueue.main.async {
                view.setNeedsDisplay(view.bounds)
            }
        }
    }

    public func clear(in view: MTKView?) {
        frameLock.lock()
        pendingPixelBuffer = nil
        hasReceivedFrame = false
        frameLock.unlock()
        if let view {
            DispatchQueue.main.async {
                view.setNeedsDisplay(view.bounds)
            }
        }
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.setNeedsDisplay(view.bounds)
    }

    public func draw(in view: MTKView) {
        frameLock.lock()
        let pixelBuffer = pendingPixelBuffer
        let vidSize = videoAspectSize
        frameLock.unlock()

        guard let drawable = view.currentDrawable,
              let renderPass = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else {
            return
        }

        if let pixelBuffer, let cache = textureCache {
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            var yTexRef: CVMetalTexture?
            var uvTexRef: CVMetalTexture?

            let yStatus = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil, .r8Unorm, width, height, 0, &yTexRef
            )
            let uvStatus = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, cache, pixelBuffer, nil, .rg8Unorm, max(1, width / 2), max(1, height / 2), 1, &uvTexRef
            )

            if yStatus == kCVReturnSuccess,
               uvStatus == kCVReturnSuccess,
               let yTexRef, let uvTexRef,
               let yTex = CVMetalTextureGetTexture(yTexRef),
               let uvTex = CVMetalTextureGetTexture(uvTexRef) {
                var scale = Self.aspectScale(drawableSize: view.drawableSize, videoSize: vidSize)
                encoder.setRenderPipelineState(pipelineState)
                encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
                encoder.setFragmentTexture(yTex, index: 0)
                encoder.setFragmentTexture(uvTex, index: 1)
                encoder.setFragmentSamplerState(samplerState, index: 0)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    public static func aspectScale(drawableSize: CGSize, videoSize: CGSize) -> SIMD2<Float> {
        guard drawableSize.width > 0, drawableSize.height > 0, videoSize.width > 0, videoSize.height > 0 else {
            return SIMD2<Float>(1, 1)
        }
        let viewAR = drawableSize.width / drawableSize.height
        let videoAR = videoSize.width / videoSize.height
        if abs(viewAR - videoAR) < 0.002 {
            return SIMD2<Float>(1, 1)
        } else if viewAR > videoAR {
            return SIMD2<Float>(Float(videoAR / viewAR), 1.0)
        } else {
            return SIMD2<Float>(1.0, Float(viewAR / videoAR))
        }
    }
}
