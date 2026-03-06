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
        cell.alpha = 1
    }

    public func didApply(context: ScrollEffectContext) {}
}
