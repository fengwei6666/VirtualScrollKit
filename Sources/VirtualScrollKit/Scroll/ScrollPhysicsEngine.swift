import CoreGraphics
import Foundation

public struct ScrollPagingConfig {
    public var pageLength: CGFloat
    public var pageSpacing: CGFloat
    public var velocityThreshold: CGFloat

    public init(pageLength: CGFloat = 0, pageSpacing: CGFloat = 0, velocityThreshold: CGFloat = 240) {
        self.pageLength = pageLength
        self.pageSpacing = pageSpacing
        self.velocityThreshold = velocityThreshold
    }

    public static let `default` = ScrollPagingConfig(pageLength: 0, pageSpacing: 0, velocityThreshold: 240)
}

public enum ScrollMode {
    case continuous
    case paging(ScrollPagingConfig)
}

final class ScrollPhysicsEngine {
    var mode: ScrollMode = .continuous
    var pointsPerSecond: CGFloat = 20
    var decelerationRate: CGFloat = 0.95
    var minDecelerationVelocity: CGFloat = 16

    func shouldDecelerate(velocity: CGFloat) -> Bool {
        abs(velocity) > minDecelerationVelocity
    }

    func nextDecelerationStep(velocity: CGFloat) -> (delta: CGFloat, newVelocity: CGFloat) {
        // Basic exponential damping model, evaluated per display frame.
        let nextVelocity = velocity * decelerationRate
        let delta = (velocity + nextVelocity) * 0.5 / 60.0
        return (delta, nextVelocity)
    }

    func easeInOut(_ t: Double) -> Double {
        if t < 0.5 {
            return 4.0 * t * t * t
        }
        return 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0
    }

    func easeOut(_ t: Double) -> Double {
        1.0 - pow(1.0 - t, 3.0)
    }

    func autoScrollDelta(speed: Float, dt: CFTimeInterval) -> CGFloat {
        // Convert speed level [1,10] to actual movement on the primary axis.
        let clampedSpeed = max(1, min(10, speed))
        return CGFloat(clampedSpeed) * pointsPerSecond * CGFloat(dt)
    }
}
