import Metal
import simd

/// A field of a landscape kept between frames in a cache fixed to the world
/// (see "world caches" in ShaderCommon.swift): something that slides across
/// the screen with the wind, or something that stays where it is.
struct WorldField {
    /// The kernel that computes the field at a texel of the world.
    var kernel: String
    /// How fast the world moves across the screen, in points per second; zero
    /// for a field that stays where it is.
    var drift: SIMD2<Float> = .zero
    /// How far from a point of the screen its scene looks the field up, in
    /// points: the cache covers this much around the screen.
    var reach: Float = 0
    /// Texels per pixel of the screen. A field that stays where it is, kept at
    /// one texel per pixel, is read back exactly as it was computed.
    var perPixel: Float = 1
    /// How many values the kernel writes for each texel: 1, 2 or 4.
    var channels: Int = 1

    var format: MTLPixelFormat {
        switch channels {
        case 1: return .r32Float
        case 2: return .rg32Float
        default: return .rgba32Float
        }
    }
}

/// The cache of one world field over one screen. It wraps around in both
/// directions, so as the world slides only the texels newly come into view
/// are filled; everything else stays where it was written.
final class WorldCache {
    let texture: MTLTexture
    let field: WorldField
    let points: CGSize
    let scale: CGFloat
    /// Texels per point.
    let density: Float
    private let pipeline: MTLComputePipelineState
    /// The world texel of the window's first texel when it was last filled.
    private var filled: SIMD2<Int>?
    /// The window in texels: the screen, the reach on every side, and one more
    /// texel each way for the interpolation between neighbours.
    private let extent: SIMD2<Int>

    /// What the shaders are told about one cache: `WorldCache` in ShaderCommon.swift.
    struct Settings {
        var drift: SIMD2<Float>
        var density: Float
        var unused: Float = 0
    }

    init?(device: MTLDevice, field: WorldField, pipeline: MTLComputePipelineState, points: CGSize, scale: CGFloat) {
        density = field.perPixel * Float(scale)
        let reach = Double(field.reach)
        extent = SIMD2(Int(((points.width + 2 * reach) * Double(density)).rounded(.up)) + 2,
                       Int(((points.height + 2 * reach) * Double(density)).rounded(.up)) + 2)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: field.format, width: extent.x, height: extent.y, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        self.texture = texture
        self.field = field
        self.pipeline = pipeline
        self.points = points
        self.scale = scale
    }

    var settings: Settings { Settings(drift: field.drift, density: density) }

    /// Fills what the screen needs at `time` and does not hold yet.
    func update(_ commands: MTLCommandBuffer, time: Double) {
        // The world under the screen's top-left corner, less the reach.
        let density = Double(self.density)
        let corner = SIMD2(-Double(field.drift.x) * time, -Double(field.drift.y) * time) - Double(field.reach)
        let origin = SIMD2(Int((corner.x * density - 0.5).rounded(.down)), Int((corner.y * density - 0.5).rounded(.down)))
        defer { filled = origin }

        guard let previous = filled, abs(origin.x - previous.x) < extent.x, abs(origin.y - previous.y) < extent.y else {
            encodeFill(commands, origin: origin, extent: extent)
            return
        }
        // The columns that came into view, the whole height of the window…
        let shift = origin &- previous
        if shift.x != 0 {
            let x = shift.x > 0 ? previous.x + extent.x : origin.x
            encodeFill(commands, origin: SIMD2(x, origin.y), extent: SIMD2(abs(shift.x), extent.y))
        }
        // …and the rows that came into view, across the columns that were already there.
        if shift.y != 0 {
            let y = shift.y > 0 ? previous.y + extent.y : origin.y
            let x = max(origin.x, previous.x)
            encodeFill(commands, origin: SIMD2(x, y), extent: SIMD2(extent.x - abs(shift.x), abs(shift.y)))
        }
    }

    private func encodeFill(_ commands: MTLCommandBuffer, origin: SIMD2<Int>, extent: SIMD2<Int>) {
        guard extent.x > 0, extent.y > 0, let encoder = commands.makeComputeCommandEncoder() else { return }
        var settings = self.settings
        var fill = (SIMD2<Int32>(Int32(origin.x), Int32(origin.y)), SIMD2<Int32>(Int32(extent.x), Int32(extent.y)))
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&settings, length: MemoryLayout<Settings>.stride, index: 0)
        encoder.setBytes(&fill, length: MemoryLayout.size(ofValue: fill), index: 1)
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let groups = MTLSize(width: (extent.x + 15) / 16, height: (extent.y + 15) / 16, depth: 1)
        encoder.dispatchThreadgroups(groups, threadsPerThreadgroup: group)
        encoder.endEncoding()
    }
}
