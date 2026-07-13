import UIKit

public struct ScrollEffectContext {
    public let axis: ScrollAxis
    public let viewportBounds: CGRect
    public let indexAtCenter: ScrollItemIndex?

    public init(axis: ScrollAxis, viewportBounds: CGRect, indexAtCenter: ScrollItemIndex?) {
        self.axis = axis
        self.viewportBounds = viewportBounds
        self.indexAtCenter = indexAtCenter
    }
}

public protocol ScrollEffectEngine: AnyObject {
    func willApply(context: ScrollEffectContext)
    func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext)
    func didApply(context: ScrollEffectContext)
}

public final class NoOpScrollEffectEngine: ScrollEffectEngine {
    public init() {}

    public func willApply(context: ScrollEffectContext) {}

    public func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext) {
        cell.transform = .identity
        cell.layer.transform = CATransform3DIdentity
        cell.layer.zPosition = 0
        cell.alpha = 1
    }

    public func didApply(context: ScrollEffectContext) {}
}

public final class FadeScaleScrollEffectEngine: ScrollEffectEngine {
    private let minScale: CGFloat
    private let minAlpha: CGFloat
    private let maxPrimaryTranslation: CGFloat

    public init(minScale: CGFloat = 0.9, minAlpha: CGFloat = 0.45, maxPrimaryTranslation: CGFloat = 18) {
        self.minScale = max(0.5, min(minScale, 1))
        self.minAlpha = max(0.1, min(minAlpha, 1))
        self.maxPrimaryTranslation = max(0, maxPrimaryTranslation)
    }

    public func willApply(context: ScrollEffectContext) {}

    public func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext) {
        let distance = normalizedDistanceToViewportCenter(attribute: attribute, context: context)
        let clamped = min(1, abs(distance))

        let scale = 1 - (1 - minScale) * clamped
        let alpha = 1 - (1 - minAlpha) * clamped
        let translation = -distance * maxPrimaryTranslation

        var transform = CGAffineTransform(scaleX: scale, y: scale)
        if context.axis == .vertical {
            transform = transform.translatedBy(x: 0, y: translation)
        } else {
            transform = transform.translatedBy(x: translation, y: 0)
        }

        cell.layer.transform = CATransform3DIdentity
        cell.layer.zPosition = 1000 - clamped * 1000
        cell.transform = transform
        cell.alpha = alpha
    }

    public func didApply(context: ScrollEffectContext) {}
}

public final class StackedCardScrollEffectEngine: ScrollEffectEngine {
    private let minScale: CGFloat
    private let maxRotationDegrees: CGFloat
    private let maxOrthogonalShift: CGFloat
    private let minAlpha: CGFloat

    public init(minScale: CGFloat = 0.84,
                maxRotationDegrees: CGFloat = 8,
                maxOrthogonalShift: CGFloat = 26,
                minAlpha: CGFloat = 0.5) {
        self.minScale = max(0.5, min(minScale, 1))
        self.maxRotationDegrees = max(0, maxRotationDegrees)
        self.maxOrthogonalShift = max(0, maxOrthogonalShift)
        self.minAlpha = max(0.1, min(minAlpha, 1))
    }

    public func willApply(context: ScrollEffectContext) {}

    public func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext) {
        let distance = normalizedDistanceToViewportCenter(attribute: attribute, context: context)
        let clamped = min(1, abs(distance))
        let sign: CGFloat = distance >= 0 ? 1 : -1

        let scale = 1 - (1 - minScale) * clamped
        let alpha = 1 - (1 - minAlpha) * clamped
        let rotation = maxRotationDegrees * .pi / 180 * sign * clamped
        let orthogonalShift = maxOrthogonalShift * clamped

        var transform = CGAffineTransform(scaleX: scale, y: scale)
        transform = transform.rotated(by: rotation)
        if context.axis == .vertical {
            transform = transform.translatedBy(x: sign * orthogonalShift, y: 0)
        } else {
            transform = transform.translatedBy(x: 0, y: sign * orthogonalShift)
        }

        cell.layer.transform = CATransform3DIdentity
        cell.layer.zPosition = 1000 - clamped * 1000
        cell.transform = transform
        cell.alpha = alpha
    }

    public func didApply(context: ScrollEffectContext) {}
}

public final class CoverFlowScrollEffectEngine: ScrollEffectEngine {
    private let maxAngleDegrees: CGFloat
    private let minScale: CGFloat
    private let minAlpha: CGFloat
    private let perspective: CGFloat
    private let maxDepth: CGFloat

    public init(maxAngleDegrees: CGFloat = 42,
                minScale: CGFloat = 0.82,
                minAlpha: CGFloat = 0.52,
                perspective: CGFloat = -1 / 700,
                maxDepth: CGFloat = 140) {
        self.maxAngleDegrees = max(0, maxAngleDegrees)
        self.minScale = max(0.5, min(minScale, 1))
        self.minAlpha = max(0.1, min(minAlpha, 1))
        self.perspective = perspective
        self.maxDepth = max(0, maxDepth)
    }

    public func willApply(context: ScrollEffectContext) {}

    public func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext) {
        let distance = normalizedDistanceToViewportCenter(attribute: attribute, context: context)
        let clamped = min(1, abs(distance))
        let sign: CGFloat = distance >= 0 ? 1 : -1

        let angle = maxAngleDegrees * .pi / 180 * clamped
        let scale = 1 - (1 - minScale) * clamped
        let alpha = 1 - (1 - minAlpha) * clamped
        let depth = -maxDepth * clamped

        var transform3D = CATransform3DIdentity
        transform3D.m34 = perspective
        transform3D = CATransform3DScale(transform3D, scale, scale, 1)
        switch context.axis {
        case .horizontal:
            transform3D = CATransform3DRotate(transform3D, sign * angle, 0, 1, 0)
        case .vertical:
            transform3D = CATransform3DRotate(transform3D, -sign * angle, 1, 0, 0)
        }
        transform3D = CATransform3DTranslate(transform3D, 0, 0, depth)

        cell.transform = .identity
        cell.layer.transform = transform3D
        cell.layer.zPosition = 1000 - clamped * 1000
        cell.alpha = alpha
    }

    public func didApply(context: ScrollEffectContext) {}
}

public final class PageFlipScrollEffectEngine: ScrollEffectEngine {
    private let maxAngleDegrees: CGFloat
    private let perspective: CGFloat
    private let minAlpha: CGFloat
    private let maxDepth: CGFloat
    private let travelRatio: CGFloat

    public init(maxAngleDegrees: CGFloat = 72,
                perspective: CGFloat = -1 / 620,
                minAlpha: CGFloat = 0.32,
                maxDepth: CGFloat = 110,
                travelRatio: CGFloat = 0.22) {
        self.maxAngleDegrees = max(0, min(maxAngleDegrees, 89))
        self.perspective = perspective
        self.minAlpha = max(0.1, min(minAlpha, 1))
        self.maxDepth = max(0, maxDepth)
        self.travelRatio = max(0, min(travelRatio, 0.45))
    }

    public func willApply(context: ScrollEffectContext) {}

    public func apply(cell: VirtualScrollCell, attribute: ScrollLayoutAttribute, context: ScrollEffectContext) {
        let distance = normalizedDistanceToViewportCenter(attribute: attribute, context: context)
        let clamped = min(1, abs(distance))
        let sign: CGFloat = distance >= 0 ? 1 : -1

        let angle = maxAngleDegrees * .pi / 180 * clamped
        let depth = -maxDepth * clamped
        let alpha = 1 - (1 - minAlpha) * pow(clamped, 1.15)

        var transform3D = CATransform3DIdentity
        transform3D.m34 = perspective
        switch context.axis {
        case .horizontal:
            let shift = attribute.frame.width * travelRatio * clamped
            transform3D = CATransform3DTranslate(transform3D, -sign * shift, 0, 0)
            transform3D = CATransform3DRotate(transform3D, sign * angle, 0, 1, 0)
        case .vertical:
            let shift = attribute.frame.height * travelRatio * clamped
            transform3D = CATransform3DTranslate(transform3D, 0, -sign * shift, 0)
            transform3D = CATransform3DRotate(transform3D, -sign * angle, 1, 0, 0)
        }
        transform3D = CATransform3DTranslate(transform3D, 0, 0, depth)

        cell.transform = .identity
        cell.layer.transform = transform3D
        cell.layer.zPosition = 1000 - clamped * 1000
        cell.alpha = alpha
    }

    public func didApply(context: ScrollEffectContext) {}
}

private func normalizedDistanceToViewportCenter(attribute: ScrollLayoutAttribute, context: ScrollEffectContext) -> CGFloat {
    let viewportLength = max(1, context.axis == .vertical ? context.viewportBounds.height : context.viewportBounds.width)
    let viewportCenter = viewportLength * 0.5
    let cellCenter = context.axis == .vertical ? attribute.frame.midY : attribute.frame.midX
    return (cellCenter - viewportCenter) / viewportLength
}
