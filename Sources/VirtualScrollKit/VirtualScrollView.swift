import UIKit

open class VirtualScrollView: UIView {
    public weak var dataSource: VirtualScrollViewDataSource?
    public weak var delegate: VirtualScrollViewDelegate?

    public var axis: ScrollAxis = .vertical {
        didSet {
            layoutEngine.axis = axis
            setNeedsLayout()
        }
    }

    public var scrollMode: ScrollMode = .continuous {
        didSet {
            scrollEngine.mode = scrollMode
        }
    }

    public var contentInset: UIEdgeInsets = .zero {
        didSet {
            setNeedsLayout()
        }
    }

    public var minimumHeaderFooterLength: CGFloat = 0.1
    public var effectEngine: ScrollEffectEngine = NoOpScrollEffectEngine()
    // If true, parent and child pans can recognize together when movement axes differ.
    public var allowsOrthogonalSimultaneousPan: Bool = true
    // Conflict policy used when child and parent pans are on the same axis.
    public var sameAxisPanPriority: SameAxisPanPriority = .parentFirst

    // Serialize mutations so frequent data updates do not interleave with rendering.
    private let updateCoordinator = ScrollUpdateCoordinator()
    private let renderEngine = ScrollRenderEngine()
    private let scrollEngine = ScrollPhysicsEngine()
    private let layoutEngine: ScrollLayoutEngine

    private(set) var snapshot: ScrollSnapshot = .empty
    private var snapshotVersion = 0

    public private(set) var contentOffset: ScrollContentOffset = .zero
    public private(set) var indexAtCenter: ScrollItemIndex = .default
    public private(set) var leadingOverscroll: CGFloat = 0
    public private(set) var trailingOverscroll: CGFloat = 0

    public private(set) var dragging = false
    public private(set) var scrolling = false
    public private(set) var decelerating = false
    public private(set) var autoScrolling = false

    private var autoSpeed: Float = 5
    private var autoScrollCallbackCounter = 0
    private var autoScrollNeedsFinalCallback = false

    private var displayLink: CADisplayLink?
    private var lastStepTime = 0.0

    private var startOffset: ScrollContentOffset = .zero
    private var startTime = 0.0
    private var scrollDuration = 0.0
    private var scrollDistance = 0.0
    private var startVelocity = CGFloat(0)

    private lazy var pan: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(didPan(_:)))
        pan.delegate = self
        return pan
    }()

    public override init(frame: CGRect) {
        self.layoutEngine = LinearScrollLayoutEngine(axis: .vertical)
        super.init(frame: frame)
        clipsToBounds = true
        addGestureRecognizer(pan)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAnimation()
    }

    open override func layoutSubviews() {
        super.layoutSubviews()
        if !bounds.equalTo(.zero) {
            relayout(emitScrollCallback: false, notifyIndexChange: false)
        }
    }

    open override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopAnimation()
        }
    }

    open override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if newSuperview == nil {
            stopAnimation()
        }
    }
}

public enum SameAxisPanPriority {
    case parentFirst
    case childFirst
}

// MARK: - Public API
extension VirtualScrollView {
    public func register(cellClass: VirtualScrollCell.Type, forIdentifier identifier: String) {
        renderEngine.register(cellClass: cellClass, forIdentifier: identifier)
    }

    public func dequeueView(_ at: ScrollItemIndex, identifier: String) -> VirtualScrollCell {
        renderEngine.dequeue(index: at, identifier: identifier)
    }

    public func itemViewAtIndexPath(_ indexPath: IndexPath, type: ScrollItemIndex.ItemType = .cell) -> VirtualScrollCell? {
        renderEngine.visibleCell(for: ScrollItemIndex(indexPath: indexPath, type: type))
    }

    public func itemViewAtPoint(_ point: CGPoint) -> VirtualScrollCell? {
        renderEngine.visibleCell(at: point)
    }

    public func reloadData() {
        // Coalesce multiple reload requests in the same busy period.
        updateCoordinator.perform(type: .coalescing, identifier: "reloadData") { [weak self] in
            self?._reloadData()
        }
    }

    public func insertSections(_ sections: [Int]) {
        guard !sections.isEmpty else { return }
        updateCoordinator.perform(type: .sequential) { [weak self] in
            self?._reloadData()
        }
    }

    public func insertItems(_ indexPaths: [IndexPath]) {
        guard !indexPaths.isEmpty else { return }
        updateCoordinator.perform(type: .sequential) { [weak self] in
            self?._reloadData()
        }
    }

    public func scrollTo(_ offset: ScrollContentOffset, animate: Bool = false) {
        guard !dragging else { return }
        guard !bounds.equalTo(.zero) else {
            contentOffset = offset
            return
        }

        stopAnimation()
        let target = clamped(offset)

        if !animate {
            let old = indexAtCenter
            contentOffset = target
            relayout(emitScrollCallback: false, notifyIndexChange: true)
            if old.compare(indexAtCenter) != .orderedSame {
                delegate?.scrollViewDidChangeIndex(self, oldIndex: old, newIndex: indexAtCenter)
            }
            return
        }

        startOffset = contentOffset
        scrollDistance = distance(from: contentOffset, to: target)
        if abs(scrollDistance) < 0.5 {
            contentOffset = target
            relayout(emitScrollCallback: false, notifyIndexChange: true)
            return
        }

        startTime = CACurrentMediaTime()
        let viewportLength = max(1, bounds.size.scrollPrimaryLength(axis: axis))
        scrollDuration = max(0.2, min(0.66, Double(abs(scrollDistance) / viewportLength)))
        scrolling = true
        startAnimation()
    }

    public func startAutoScroll(_ speed: Float) {
        autoSpeed = max(1, min(10, speed))
        guard !autoScrolling else { return }
        stopAnimation()
        autoScrolling = true
        lastStepTime = CACurrentMediaTime()
        startAnimation()
    }

    public func stopAutoScroll() {
        stopAnimation()
    }
}

// MARK: - Data + Layout
private extension VirtualScrollView {
    func _reloadData() {
        guard let dataSource = dataSource, !bounds.equalTo(.zero) else { return }

        snapshotVersion += 1
        let sectionCount = max(0, dataSource.numberOfSections(in: self))
        var sections: [ScrollSectionSnapshot] = []
        sections.reserveCapacity(sectionCount)
        for section in 0..<sectionCount {
            let count = max(0, dataSource.scrollView(self, numberOfItemsInSection: section))
            sections.append(ScrollSectionSnapshot(itemCount: count))
        }
        snapshot = ScrollSnapshot(version: snapshotVersion, sections: sections)

        // Full data refresh invalidates visible mapping; rebuild from current anchor.
        renderEngine.clearVisibleCells()
        contentOffset = clamped(contentOffset)
        relayout(emitScrollCallback: false, notifyIndexChange: false)
    }

    func context() -> ScrollLayoutContext {
        ScrollLayoutContext(
            axis: axis,
            snapshot: snapshot,
            viewportSize: bounds.size,
            contentInset: contentInset,
            minimumHeaderFooterLength: minimumHeaderFooterLength,
            lengthProvider: { [weak self] index in
                guard let self = self, let dataSource = self.dataSource else { return 0 }
                return dataSource.scrollView(self, lengthFor: index)
            }
        )
    }

    func clamped(_ offset: ScrollContentOffset) -> ScrollContentOffset {
        layoutEngine.clamp(offset, context: context())
    }

    func relayout(emitScrollCallback: Bool, notifyIndexChange: Bool) {
        guard let dataSource = dataSource else { return }
        guard snapshot.numberOfSections > 0 else {
            renderEngine.clearVisibleCells()
            return
        }

        let result = layoutEngine.visibleLayout(from: contentOffset, context: context())
        contentOffset = result.resolvedOffset
        leadingOverscroll = result.leadingOverscroll
        trailingOverscroll = result.trailingOverscroll

        let oldCenter = indexAtCenter
        if let center = result.indexAtCenter {
            indexAtCenter = center
        }

        renderEngine.render(attributes: result.attributes, in: self) { index in
            dataSource.scrollView(self, viewFor: index)
        }

        let effectContext = ScrollEffectContext(axis: axis, viewportBounds: bounds, indexAtCenter: result.indexAtCenter)
        effectEngine.willApply(context: effectContext)
        result.attributes.forEach { attribute in
            if let cell = renderEngine.visibleCell(for: attribute.index) {
                effectEngine.apply(cell: cell, attribute: attribute, context: effectContext)
            }
        }
        effectEngine.didApply(context: effectContext)

        if notifyIndexChange, oldCenter.compare(indexAtCenter) != .orderedSame {
            delegate?.scrollViewDidChangeIndex(self, oldIndex: oldCenter, newIndex: indexAtCenter)
        }

        if emitScrollCallback {
            if autoScrolling {
                // Throttle callbacks in auto mode to reduce high-frequency delegate pressure.
                autoScrollCallbackCounter += 1
                autoScrollNeedsFinalCallback = true
                if autoScrollCallbackCounter >= 3 {
                    delegate?.scrollViewDidScroll(self)
                    autoScrollCallbackCounter = 0
                    autoScrollNeedsFinalCallback = false
                }
            } else {
                delegate?.scrollViewDidScroll(self)
            }
        }
    }
}

// MARK: - Gesture + Animation
private extension VirtualScrollView {
    @objc func didPan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            stopAnimation()
            dragging = true
            delegate?.scrollViewWillBeginDragging(self)
        case .changed:
            guard dragging else { return }
            let translation = pan.translation(in: pan.view).scrollPrimaryLength(axis: axis)
            let next = layoutEngine.targetOffset(from: contentOffset, delta: -translation, context: context())
            contentOffset = next
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            pan.setTranslation(.zero, in: pan.view)
        case .ended, .cancelled, .failed:
            dragging = false
            startVelocity = pan.velocity(in: pan.view).scrollPrimaryLength(axis: axis)
            decelerating = scrollEngine.shouldDecelerate(velocity: startVelocity)
            delegate?.scrollViewDidEndDragging(self, willDecelerate: decelerating)

            if decelerating {
                lastStepTime = CACurrentMediaTime()
                startAnimation()
            } else {
                applyPagingIfNeeded()
            }
        default:
            break
        }
    }

    @objc func step() {
        guard !dragging else { return }
        let now = CACurrentMediaTime()

        if scrolling {
            let t = min(1.0, (now - startTime) / max(0.001, scrollDuration))
            let delta = scrollDistance * CGFloat(scrollEngine.easeInOut(t))
            contentOffset = layoutEngine.targetOffset(from: startOffset, delta: delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            if t >= 0.99999 {
                scrolling = false
                delegate?.scrollViewDidEndScrollAnimation(self)
                applyPagingIfNeeded()
            }
            return
        }

        if decelerating {
            lastStepTime = now
            let stepData = scrollEngine.nextDecelerationStep(velocity: startVelocity)
            startVelocity = stepData.newVelocity
            contentOffset = layoutEngine.targetOffset(from: contentOffset, delta: -stepData.delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            if abs(startVelocity) <= 1 {
                decelerating = false
                delegate?.scrollViewDidEndDecelerating(self)
                applyPagingIfNeeded()
            }
            return
        }

        if autoScrolling {
            let dt = max(0, min(1.0 / 30.0, now - lastStepTime))
            lastStepTime = now
            let delta = scrollEngine.autoScrollDelta(speed: autoSpeed, dt: dt)
            contentOffset = layoutEngine.targetOffset(from: contentOffset, delta: delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            if trailingOverscroll > 0.00001 {
                if autoScrollNeedsFinalCallback {
                    delegate?.scrollViewDidScroll(self)
                    autoScrollNeedsFinalCallback = false
                }
                delegate?.scrollViewDidAutoScrollToEnd(self)
                stopAutoScroll()
            }
            return
        }

        stopAnimation()
    }

    func startAnimation() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(step))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60)
        } else {
            link.preferredFramesPerSecond = 60
        }
        displayLink = link
        link.add(to: .main, forMode: .common)
    }

    func stopAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        scrolling = false
        decelerating = false

        if autoScrolling && autoScrollNeedsFinalCallback {
            delegate?.scrollViewDidScroll(self)
        }
        autoScrolling = false
        autoScrollCallbackCounter = 0
        autoScrollNeedsFinalCallback = false
    }

    func applyPagingIfNeeded() {
        guard case let .paging(config) = scrollMode else { return }

        let length = itemLength(for: contentOffset.index)
        guard length > 0 else { return }

        var target = contentOffset
        // Fast swipe uses velocity to decide direction; slow swipe snaps by half-page threshold.
        if abs(startVelocity) > config.velocityThreshold {
            if startVelocity > 0 {
                let nextOffset = layoutEngine.targetOffset(from: contentOffset, delta: length, context: context())
                target = ScrollContentOffset(index: nextOffset.index, offset: 0)
            } else {
                let previousOffset = layoutEngine.targetOffset(from: contentOffset, delta: -length, context: context())
                target = ScrollContentOffset(index: previousOffset.index, offset: 0)
            }
        } else if contentOffset.offset > length * 0.5 {
            let nextOffset = layoutEngine.targetOffset(from: contentOffset, delta: length - contentOffset.offset, context: context())
            target = ScrollContentOffset(index: nextOffset.index, offset: 0)
        } else {
            target = ScrollContentOffset(index: contentOffset.index, offset: 0)
        }

        if target.index.compare(contentOffset.index) != .orderedSame || abs(target.offset - contentOffset.offset) > 0.5 {
            scrollTo(target, animate: true)
        }
    }

    func itemLength(for index: ScrollItemIndex) -> CGFloat {
        guard let dataSource = dataSource else { return 0 }
        return dataSource.scrollView(self, lengthFor: index)
    }

    func distance(from: ScrollContentOffset, to: ScrollContentOffset) -> CGFloat {
        let context = context()
        var current = from
        var total: CGFloat = 0

        while true {
            let compare = current.index.compare(to.index)
            switch compare {
            case .orderedAscending:
                let length = itemLength(for: current.index)
                total += length - current.offset
                let next = layoutEngine.targetOffset(from: current, delta: length - current.offset, context: context)
                if next.index.compare(current.index) == .orderedSame {
                    return total
                }
                current = ScrollContentOffset(index: next.index, offset: 0)
            case .orderedSame:
                total += to.offset - current.offset
                return total
            case .orderedDescending:
                total -= current.offset
                let previous = layoutEngine.targetOffset(from: current, delta: -current.offset - 1, context: context)
                if previous.index.compare(current.index) == .orderedSame {
                    return total
                }
                let previousLength = itemLength(for: previous.index)
                current = ScrollContentOffset(index: previous.index, offset: previousLength)
            }
        }
    }
}

extension VirtualScrollView: UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer == pan else { return true }
        let touchedView = touch.view

        if let resolverDecision = resolveParentPanDecision(from: touchedView), resolverDecision == false {
            return false
        }

        // Build explicit failure dependencies for recognizers in the touched subtree.
        let childPans = collectAncestorPanRecognizers(from: touchedView)
        switch sameAxisPanPriority {
        case .parentFirst:
            childPans.forEach { $0.require(toFail: pan) }
        case .childFirst:
            childPans.forEach { pan.require(toFail: $0) }
        }
        return true
    }

    open override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == pan else { return true }
        let translation = pan.translation(in: pan.view)
        let primary = axis == .vertical ? abs(translation.y) : abs(translation.x)
        let secondary = axis == .vertical ? abs(translation.x) : abs(translation.y)
        return primary - secondary > 0.1 || primary > 50
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer == pan else { return false }
        guard allowsOrthogonalSimultaneousPan else { return false }
        guard let otherPan = otherGestureRecognizer as? UIPanGestureRecognizer else { return false }
        return isOrthogonal(to: otherPan)
    }
}

private extension VirtualScrollView {
    func collectAncestorPanRecognizers(from view: UIView?) -> [UIPanGestureRecognizer] {
        var result: [UIPanGestureRecognizer] = []
        var seen: Set<ObjectIdentifier> = []
        var current = view

        while let node = current, node !== self {
            for recognizer in node.gestureRecognizers ?? [] {
                guard let panRecognizer = recognizer as? UIPanGestureRecognizer else { continue }
                guard panRecognizer !== pan else { continue }
                let id = ObjectIdentifier(panRecognizer)
                if seen.contains(id) { continue }
                seen.insert(id)
                result.append(panRecognizer)
            }
            current = node.superview
        }

        return result
    }

    func resolveParentPanDecision(from view: UIView?) -> Bool? {
        var current = view
        while let node = current, node !== self {
            if let resolver = node as? VirtualScrollPanConflictResolver {
                return resolver.virtualScrollView(self, shouldParentHandlePan: pan)
            }
            current = node.superview
        }
        return nil
    }

    func dominantAxis(for recognizer: UIPanGestureRecognizer) -> ScrollAxis {
        let velocity = recognizer.velocity(in: recognizer.view)
        let useTranslation = abs(velocity.x) < 1 && abs(velocity.y) < 1
        let sample = useTranslation ? recognizer.translation(in: recognizer.view) : velocity
        return abs(sample.y) >= abs(sample.x) ? .vertical : .horizontal
    }

    func isOrthogonal(to otherPan: UIPanGestureRecognizer) -> Bool {
        dominantAxis(for: pan) != dominantAxis(for: otherPan)
    }
}
