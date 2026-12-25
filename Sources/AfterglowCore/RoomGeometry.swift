import simd

/// Hue measures depth toward the display and height from the room's center.
/// RealityKit uses Y for height and the camera looks along negative Z.
public enum RoomGeometry {
    public static let halfSize = SIMD3<Float>(1.65, 0.78, 1.05)

    public static func world(_ point: Channel.Position) -> SIMD3<Float> {
        SIMD3(point.x, point.z, -point.y) * halfSize
    }

    /// Intersect both pointer rays with the same plane. Keeping the original
    /// grab offset prevents a strip from jumping to its center on mouse-down.
    public static func translation(from start: SIMD3<Float>, to end: SIMD3<Float>,
                                   camera: SIMD3<Float>, anchor: Channel.Position,
                                   vertical: Bool) -> Channel.Position? {
        let point = world(anchor)
        let normal = vertical ? SIMD3<Float>(camera.x - point.x, 0, camera.z - point.z) : [0, 1, 0]
        let distance = simd_dot(point - camera, normal)
        func intersection(_ ray: SIMD3<Float>) -> SIMD3<Float>? {
            let divisor = simd_dot(ray, normal)
            guard abs(divisor) > 0.0001, distance / divisor > 0 else { return nil }
            return ray * (distance / divisor)
        }
        guard let a = intersection(start), let b = intersection(end) else { return nil }
        let shift = (b - a) / halfSize
        return vertical ? .init(x: 0, y: 0, z: shift.y) : .init(x: shift.x, y: -shift.z, z: 0)
    }
}
