import Metal
import simd

/// A landscape drawn on a grid of its own, coarser than the screen's pixels,
/// works out each cell once per frame in a pass of its own (see "cell passes"
/// in ShaderCommon.swift); the scene then reads the cell under each pixel.
struct CellPass {
    /// The fragment function that works out one cell.
    var function: String
    /// The width and height of a cell, in points.
    var cell: SIMD2<Float>
    /// How many textures of four values each the function writes for a cell.
    var targets: Int
}

/// The textures one landscape's cell pass writes, for one screen.
final class CellTargets {
    let pass: CellPass
    let points: CGSize
    let textures: [MTLTexture]

    init?(device: MTLDevice, pass: CellPass, points: CGSize) {
        // Every cell the screen touches, the last ones cut off by its edges.
        let columns = Int((points.width / CGFloat(pass.cell.x)).rounded(.up))
        let rows = Int((points.height / CGFloat(pass.cell.y)).rounded(.up))
        var textures: [MTLTexture] = []
        for _ in 0..<pass.targets {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: max(columns, 1), height: max(rows, 1), mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            textures.append(texture)
        }
        self.pass = pass
        self.points = points
        self.textures = textures
    }

    var descriptor: MTLRenderPassDescriptor {
        let descriptor = MTLRenderPassDescriptor()
        for (i, texture) in textures.enumerated() {
            descriptor.colorAttachments[i].texture = texture
            descriptor.colorAttachments[i].loadAction = .dontCare
            descriptor.colorAttachments[i].storeAction = .store
        }
        return descriptor
    }
}
