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
    public var bounces: Bool = true
    public var bounceDistance: CGFloat = 120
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
    private var scrollUsesBounceCurve = false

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
        scrollUsesBounceCurve = false
        scrolling = true
        startAnimation()
    }

    /// Switch axis and mode while preserving current item index.
    /// The in-item offset is reset to 0 so caller can keep a stable page anchor.
    public func switchScrollBehaviorKeepingIndex(axis: ScrollAxis, mode: ScrollMode) {
        guard !dragging else { return }
        let anchorIndex = preferredBehaviorSwitchAnchorIndex()
        let target = ScrollContentOffset(index: anchorIndex, offset: 0)

        stopAnimation()
        self.axis = axis
        scrollMode = mode

        guard !bounds.equalTo(.zero) else {
            contentOffset = target
            return
        }

        contentOffset = clamped(target)
        relayout(emitScrollCallback: false, notifyIndexChange: true)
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

private extension VirtualScrollView {
    func preferredBehaviorSwitchAnchorIndex() -> ScrollItemIndex {
        if isIndexRepresentableInSnapshot(indexAtCenter) {
            return indexAtCenter
        }
        return contentOffset.index
    }

    func isIndexRepresentableInSnapshot(_ index: ScrollItemIndex) -> Bool {
        let section = index.indexPath.section
        guard section >= 0, section < snapshot.numberOfSections else { return false }
        if index.type == .cell {
            let row = index.indexPath.row
            return row >= 0 && row < snapshot.numberOfItems(in: section)
        }
        return true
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
            allowsEdgeBounce: bounces,
            edgeBounceDistance: bounceDistance,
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
            if case .paging = scrollMode {
                decelerating = false
                delegate?.scrollViewDidEndDragging(self, willDecelerate: false)
                if !applyBounceIfNeeded() {
                    applyPagingIfNeeded(velocity: startVelocity)
                }
            } else {
                decelerating = scrollEngine.shouldDecelerate(velocity: startVelocity)
                delegate?.scrollViewDidEndDragging(self, willDecelerate: decelerating)

                if decelerating {
                    lastStepTime = CACurrentMediaTime()
                    startAnimation()
                } else {
                    if !applyBounceIfNeeded() {
                        applyPagingIfNeeded()
                    }
                }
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
            let progress = scrollUsesBounceCurve ? scrollEngine.easeOut(t) : scrollEngine.easeInOut(t)
            let delta = scrollDistance * CGFloat(progress)
            contentOffset = layoutEngine.targetOffset(from: startOffset, delta: delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            if t >= 0.99999 {
                scrolling = false
                scrollUsesBounceCurve = false
                delegate?.scrollViewDidEndScrollAnimation(self)
                if !applyBounceIfNeeded() {
                    applyPagingIfNeeded()
                }
            }
            return
        }

        if decelerating {
            lastStepTime = now
            let stepData = scrollEngine.nextDecelerationStep(velocity: startVelocity)
            startVelocity = stepData.newVelocity
            contentOffset = layoutEngine.targetOffset(from: contentOffset, delta: -stepData.delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)

            let overscroll = max(leadingOverscroll, trailingOverscroll)
            if overscroll > 0.5 {
                // Edge overscroll should quickly hand off to bounce-back rather than long tail deceleration.
                startVelocity *= 0.65
                if abs(startVelocity) <= 45 {
                    decelerating = false
                    delegate?.scrollViewDidEndDecelerating(self)
                    if !applyBounceIfNeeded() {
                        applyPagingIfNeeded()
                    }
                    return
                }
            }

            if abs(startVelocity) <= 1 {
                decelerating = false
                delegate?.scrollViewDidEndDecelerating(self)
                if !applyBounceIfNeeded() {
                    applyPagingIfNeeded()
                }
            }
            return
        }

        if autoScrolling {
            let dt = max(0, min(1.0 / 30.0, now - lastStepTime))
            lastStepTime = now
            let delta = scrollEngine.autoScrollDelta(speed: autoSpeed, dt: dt)
            contentOffset = layoutEngine.targetOffset(from: contentOffset, delta: delta, context: context())
            relayout(emitScrollCallback: true, notifyIndexChange: true)
            let reachedTrailingEdge = trailingOverscroll > 0.00001 || (!bounces && isAtTrailingEdge())
            if reachedTrailingEdge {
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
        scrollUsesBounceCurve = false

        if autoScrolling && autoScrollNeedsFinalCallback {
            delegate?.scrollViewDidScroll(self)
        }
        autoScrolling = false
        autoScrollCallbackCounter = 0
        autoScrollNeedsFinalCallback = false
    }

    func applyPagingIfNeeded(velocity: CGFloat? = nil) {
        guard case let .paging(config) = scrollMode else { return }

        let canonical = canonicalPagingOffset(from: contentOffset)
        let cellLength = itemLength(for: canonical.index)
        guard cellLength > 0 else { return }
        let pageLength = config.pageLength > 0 ? config.pageLength : cellLength
        let pageStep = max(1, pageLength + config.pageSpacing)

        var target = canonical
        // delta>0 means content moves toward trailing side; pan velocity sign is opposite.
        let decisionVelocity = -(velocity ?? startVelocity)
        // Fast swipe uses velocity to decide direction; slow swipe snaps by half-page threshold.
        if abs(decisionVelocity) > config.velocityThreshold {
            let epsilon: CGFloat = 0.001
            if decisionVelocity > 0 {
                // Move at most one page toward trailing side.
                let deltaToNext = max(epsilon, cellLength - canonical.offset + config.pageSpacing + epsilon)
                let nextOffset = layoutEngine.targetOffset(from: canonical, delta: deltaToNext, context: context())
                target = ScrollContentOffset(index: nextOffset.index, offset: 0)
            } else if canonical.offset > epsilon {
                // Already inside this page range; fast reverse should settle to this page start, not skip one more page.
                target = ScrollContentOffset(index: canonical.index, offset: 0)
            } else {
                // At exact page boundary, move one page toward leading side.
                let previousOffset = layoutEngine.targetOffset(from: canonical, delta: -epsilon - config.pageSpacing, context: context())
                target = ScrollContentOffset(index: previousOffset.index, offset: 0)
            }
        } else if canonical.offset > cellLength * 0.5 {
            let deltaToNext = max(0.001, cellLength - canonical.offset + 0.001)
            let nextOffset = layoutEngine.targetOffset(from: canonical, delta: deltaToNext, context: context())
            target = ScrollContentOffset(index: nextOffset.index, offset: 0)
        } else {
            target = ScrollContentOffset(index: canonical.index, offset: 0)
        }

        if target.index.compare(contentOffset.index) != .orderedSame || abs(target.offset - contentOffset.offset) > 0.5 {
            // Avoid paging chain on animation completion; next decision should come from next gesture.
            startVelocity = 0
            scrollTo(target, animate: true)
        }
    }

    func canonicalPagingOffset(from raw: ScrollContentOffset) -> ScrollContentOffset {
        var offset = raw
        let epsilon: CGFloat = 0.0001
        while true {
            let length = itemLength(for: offset.index)
            guard length > 0, offset.offset >= length - epsilon else { break }
            let advanced = layoutEngine.targetOffset(from: offset, delta: epsilon, context: context())
            if advanced.index.compare(offset.index) == .orderedSame {
                break
            }
            offset = advanced
        }
        return offset
    }

    func isAtTrailingEdge() -> Bool {
        let probe = layoutEngine.targetOffset(from: contentOffset, delta: 1, context: context())
        return probe.index.compare(contentOffset.index) == .orderedSame && abs(probe.offset - contentOffset.offset) <= 0.0001
    }

    @discardableResult
    func applyBounceIfNeeded() -> Bool {
        guard bounces else { return false }
        guard !dragging, !decelerating, !scrolling else { return false }

        let target = clamped(contentOffset)
        if target.index.compare(contentOffset.index) != .orderedSame || abs(target.offset - contentOffset.offset) > 0.5 {
            startBounceAnimation(to: target)
            return true
        }
        return false
    }

    func startBounceAnimation(to target: ScrollContentOffset) {
        stopAnimation()
        startOffset = contentOffset
        scrollDistance = distance(from: contentOffset, to: target)
        if abs(scrollDistance) < 0.5 {
            contentOffset = target
            relayout(emitScrollCallback: false, notifyIndexChange: true)
            return
        }

        let viewportLength = max(1, bounds.size.scrollPrimaryLength(axis: axis))
        let normalized = min(1, Double(abs(scrollDistance) / viewportLength))
        scrollDuration = max(0.12, min(0.22, 0.12 + normalized * 0.10))
        startTime = CACurrentMediaTime()
        scrollUsesBounceCurve = true
        scrolling = true
        startAnimation()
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

        if let shouldParentHandlePan = resolveParentPanDecision(from: touchedView),
           shouldParentHandlePan {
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

        current = superview
        while let node = current {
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
