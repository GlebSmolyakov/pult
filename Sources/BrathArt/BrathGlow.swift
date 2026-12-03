import AppKit
import Metal

private enum BrathGlowError: Error {
    case unavailable(String)
}

public enum BrathGlowEvent: Equatable {
    case eat, snap, fallAsleep
}

public final class BrathGlow {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    public convenience init?(device: MTLDevice?) {
        guard let device else { return nil }
        do { try self.init(availableDevice: device) }
        catch { return nil }
    }

    private init(availableDevice device: MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else {
            throw BrathGlowError.unavailable("Очередь Metal недоступна")
        }
        self.device = device
        self.queue = queue
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct Uniforms { float2 origin; float2 extent; float time; float event; float dark; float count; };
        vertex float4 fullscreen(uint id [[vertex_id]]) {
            float2 p = float2((id << 1) & 2, id & 2);
            return float4(p * 2.0 - 1.0, 0.0, 1.0);
        }
        float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
        float noise(float2 p) {
            float2 i = floor(p), f = fract(p);
            f = f * f * (3.0 - 2.0 * f);
            return mix(mix(hash(i), hash(i + float2(1, 0)), f.x),
                       mix(hash(i + float2(0, 1)), hash(i + 1.0), f.x), f.y);
        }
        fragment float4 aurora(float4 pixel [[position]], constant Uniforms &u [[buffer(0)]], constant float2 *outline [[buffer(1)]]) {
            float2 p = pixel.xy * 0.5 + u.origin;
            float distance = 10000.0;
            float2 nearest = p;
            bool inside = false;
            uint count = uint(u.count);
            for (uint i = 0; i < count; ++i) {
                float2 a = outline[i], b = outline[(i + 1) % count];
                float2 edge = b - a;
                float along = clamp(dot(p - a, edge) / max(dot(edge, edge), 0.00001), 0.0, 1.0);
                float2 candidate = a + edge * along;
                float candidateDistance = length(p - candidate);
                if (candidateDistance < distance) { distance = candidateDistance; nearest = candidate; }
                if ((a.y > p.y) != (b.y > p.y)) {
                    if (p.x < a.x + (p.y - a.y) * edge.x / edge.y) { inside = !inside; }
                }
            }
            float t = u.time * (u.event == 3.0 ? 0.18 : 0.65);
            float n = noise(float2((p.x - 771.5) * 0.047 - t * 0.32, p.y * 0.09 + t * 0.18));
            float outside = inside ? 0.0 : distance;
            float halo = pow(max(1.0 - outside / 8.0, 0.0), 1.65);
            float envelope = u.event == 2.0 ? exp(-pow((u.time - 0.12) / 0.085, 2.0)) : smoothstep(0.0, 0.12, u.time) * (1.0 - smoothstep(1.2, 1.8, u.time));
            float sleepEntry = smoothstep(0.0, 0.35, u.time) * (1.0 - smoothstep(0.35, 1.8, u.time));
            float strength = u.event == 3.0 ? 0.222222 * sleepEntry : (u.event == 2.0 ? 0.30 : 0.444444) * envelope;
            float lighting = 1.0 - 0.50 * smoothstep(800.0, 998.0, nearest.x);
            float gain = mix(1.0, 0.90, u.dark);
            float alpha = halo * strength * lighting * gain;
            float3 amber = mix(float3(1.0, 0.68, 0.35), float3(1.0, 0.78, 0.50), n);
            float3 lavender = mix(float3(0.64, 0.56, 0.80), float3(0.83, 0.77, 0.94), n);
            float3 pearl = float3(168.0, 204.0, 255.0) / 255.0;
            float3 color = u.event == 3.0 ? lavender : (u.event == 2.0 ? pearl : amber);
            return float4(color * alpha, alpha);
        }
        """
        let library = try device.makeLibrary(source: source, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreen")
        descriptor.fragmentFunction = library.makeFunction(name: "aurora")
        descriptor.colorAttachments[0].pixelFormat = .rgba8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    public func render(event: BrathGlowEvent, shape: CGPath, size: CGSize, progress: Double) -> CGImage? {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= 8192,
              size.height <= 8192,
              progress.isFinite, abs(progress) <= Double(Float.greatestFiniteMagnitude),
              !shape.isEmpty else { return nil }
        let bounds = shape.boundingBoxOfPath
        guard !bounds.isNull, bounds.minX.isFinite, bounds.minY.isFinite, bounds.maxX.isFinite, bounds.maxY.isFinite else { return nil }
        let origin = CGPoint(x: 864 - bounds.midX, y: -bounds.minY)
        var transform = CGAffineTransform(translationX: origin.x, y: origin.y)
        guard let canonical = shape.copy(using: &transform) else { return nil }
        let value: Float
        switch event {
        case .eat: value = 1
        case .snap: value = 2
        case .fallAsleep: value = 3
        }
        let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return try? render(width: Int(ceil(size.width * 2)), height: Int(ceil(size.height * 2)), origin: origin,
                           event: value, time: Float(progress), dark: dark, contour: NSBezierPath(cgPath: canonical))
    }

    private func outline(_ contour: NSBezierPath) throws -> [SIMD2<Float>] {
        let copy = contour.copy() as! NSBezierPath
        copy.flatness = 0.05
        let flattened = copy.flattened
        var points = [NSPoint](repeating: .zero, count: 3)
        var result: [SIMD2<Float>] = []
        for index in 0..<flattened.elementCount {
            switch flattened.element(at: index, associatedPoints: &points) {
            case .moveTo, .lineTo:
                let point = SIMD2(Float(points[0].x), Float(points[0].y))
                if result.last != point { result.append(point) }
            case .closePath: break
            default: throw BrathGlowError.unavailable("Не удалось разложить контур свечения")
            }
        }
        if result.last == result.first { result.removeLast() }
        guard result.count >= 3 else { throw BrathGlowError.unavailable("Контур свечения пуст") }
        return result
    }

    private func render(width: Int, height: Int, origin: CGPoint, event: Float, time: Float, dark: Bool, contour: NSBezierPath) throws -> CGImage {
        let vertices = try outline(contour)
        guard let outlineBuffer = vertices.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else {
            throw BrathGlowError.unavailable("Буфер контура свечения недоступен")
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let command = queue.makeCommandBuffer() else {
            throw BrathGlowError.unavailable("Текстура или буфер команд Metal недоступны")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            throw BrathGlowError.unavailable("Кодировщик Metal недоступен")
        }
        var uniforms: [Float] = [Float(origin.x), Float(origin.y), Float(width) / 2, Float(height) / 2, time, event, dark ? 1 : 0, Float(vertices.count)]
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: uniforms.count * MemoryLayout<Float>.size, index: 0)
        encoder.setFragmentBuffer(outlineBuffer, offset: 0, index: 1)
        let area = contour.bounds.insetBy(dx: -8, dy: -8)
        let left = max(0, Int(floor((area.minX - origin.x) * 2)))
        let top = max(0, Int(floor((area.minY - origin.y) * 2)))
        let right = min(width, Int(ceil((area.maxX - origin.x) * 2)))
        let bottom = min(height, Int(ceil((area.maxY - origin.y) * 2)))
        if right > left, bottom > top {
            encoder.setScissorRect(MTLScissorRect(x: left, y: top, width: right - left, height: bottom - top))
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw BrathGlowError.unavailable("Не удалось прочитать изображение Metal")
        }
        return image
    }

}
