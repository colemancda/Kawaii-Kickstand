import Foundation
import RealityKit

@MainActor enum ToyProps {
    /// Put the imported mesh under a unit-scale actor so race motion and rider attachment
    /// can animate the actor independently of the artist's origin and export scale.
    static func load(_ name: String, extent: Float, bottom: Float? = nil) async throws -> Entity {
        guard let url = resourceURL(name, "usdz") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name + ".usdz"])
        }
        let mesh = try await Entity(contentsOf: url)
        let wrapper = Entity()
        wrapper.addChild(mesh)
        let bounds = mesh.visualBounds(relativeTo: wrapper)
        let size = max(bounds.extents.x, bounds.extents.y, bounds.extents.z)
        guard size.isFinite, size > 0 else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        let scale = extent / size
        mesh.scale *= scale
        mesh.position = (mesh.position - bounds.center) * scale
        if let bottom {
            mesh.position.y += bottom + bounds.extents.y * scale / 2
        }
        return wrapper
    }
}
