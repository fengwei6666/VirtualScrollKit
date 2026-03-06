import UIKit

struct ScrollLayoutContext {
    let axis: ScrollAxis
    let snapshot: ScrollSnapshot
    let viewportSize: CGSize
    let contentInset: UIEdgeInsets
    let minimumHeaderFooterLength: CGFloat
    let allowsEdgeBounce: Bool
    let edgeBounceDistance: CGFloat
    let lengthProvider: (ScrollItemIndex) -> CGFloat
}

protocol ScrollLayoutEngine: AnyObject {
    var axis: ScrollAxis { get set }
    func clamp(_ offset: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollContentOffset
    func targetOffset(from: ScrollContentOffset, delta: CGFloat, context: ScrollLayoutContext) -> ScrollContentOffset
    func visibleLayout(from: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollVisibleLayoutResult
}

final class LinearScrollLayoutEngine: ScrollLayoutEngine {
    private struct ScrollBounds {
        let first: ScrollItemIndex
        let last: ScrollItemIndex
        let totalLength: CGFloat
        let minPosition: CGFloat
        let maxPosition: CGFloat
    }

    var axis: ScrollAxis

    init(axis: ScrollAxis) {
        self.axis = axis
    }

    func clamp(_ offset: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollContentOffset {
        guard let bounds = bounds(in: context) else { return .zero }
        let normalized = normalize(offset, context: context, preserveEdgeOverscroll: true)
        let positionValue = position(of: normalized, bounds: bounds, context: context)
        let clampedPosition = min(max(positionValue, bounds.minPosition), bounds.maxPosition)
        return contentOffset(from: clampedPosition, bounds: bounds, context: context)
    }

    func targetOffset(from: ScrollContentOffset, delta: CGFloat, context: ScrollLayoutContext) -> ScrollContentOffset {
        guard abs(delta) > 0.0001 else { return from }
        guard let bounds = bounds(in: context) else { return .zero }

        let normalized = normalize(from, context: context, preserveEdgeOverscroll: true)
        let currentPosition = position(of: normalized, bounds: bounds, context: context)
        let adjustedDelta = applyEdgeDampingIfNeeded(delta: delta, position: currentPosition, bounds: bounds, context: context)
        var nextPosition = currentPosition + adjustedDelta
        if !context.allowsEdgeBounce {
            nextPosition = min(max(nextPosition, bounds.minPosition), bounds.maxPosition)
        }

        return contentOffset(from: nextPosition, bounds: bounds, context: context)
    }

    func visibleLayout(from: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollVisibleLayoutResult {
        // Build visible attributes by scanning from the resolved anchor index.
        guard let bounds = bounds(in: context) else {
            return ScrollVisibleLayoutResult(
                resolvedOffset: .zero,
                attributes: [],
                indexAtCenter: nil,
                leadingOverscroll: 0,
                trailingOverscroll: 0
            )
        }

        let normalized = normalize(from, context: context, preserveEdgeOverscroll: true)
        let resolved: ScrollContentOffset
        if context.allowsEdgeBounce {
            resolved = normalized
        } else {
            let positionValue = position(of: normalized, bounds: bounds, context: context)
            let clampedPosition = min(max(positionValue, bounds.minPosition), bounds.maxPosition)
            resolved = contentOffset(from: clampedPosition, bounds: bounds, context: context)
        }
        guard hasItem(resolved.index, context: context) else {
            return ScrollVisibleLayoutResult(
                resolvedOffset: .zero,
                attributes: [],
                indexAtCenter: nil,
                leadingOverscroll: 0,
                trailingOverscroll: 0
            )
        }

        let viewportLength = context.viewportSize.scrollPrimaryLength(axis: axis)
        let leadingInset = context.contentInset.scrollLeadingInset(axis: axis)
        let trailingInset = context.contentInset.scrollTrailingInset(axis: axis)
        let centerValue = viewportLength * 0.5

        var attributes: [ScrollLayoutAttribute] = []
        var current = resolved.index
        var cursor = -resolved.offset
        var centerIndex: ScrollItemIndex?

        while true {
            guard hasItem(current, context: context) else { break }

            let length = itemLength(current, context: context)
            let frame = makeFrame(start: cursor, length: length, viewport: context.viewportSize)
            attributes.append(ScrollLayoutAttribute(index: current, frame: frame))

            if centerIndex == nil, cursor <= centerValue, centerValue <= cursor + length {
                centerIndex = current
            }

            cursor += length
            if cursor > viewportLength + trailingInset + 0.5 {
                break
            }

            guard let next = nextIndex(after: current, context: context) else {
                break
            }
            current = next
        }

        let resolvedPosition = position(of: resolved, bounds: bounds, context: context)
        let leadingOverscroll = max(0, bounds.minPosition - resolvedPosition)
        let trailingOverscroll = max(0, resolvedPosition - bounds.maxPosition)

        return ScrollVisibleLayoutResult(
            resolvedOffset: resolved,
            attributes: attributes,
            indexAtCenter: centerIndex ?? attributes.first?.index,
            leadingOverscroll: leadingOverscroll,
            trailingOverscroll: trailingOverscroll
        )
    }

    private func makeFrame(start: CGFloat, length: CGFloat, viewport: CGSize) -> CGRect {
        switch axis {
        case .vertical:
            return CGRect(x: 0, y: start, width: viewport.width, height: length)
        case .horizontal:
            return CGRect(x: start, y: 0, width: length, height: viewport.height)
        }
    }

    private func itemLength(_ index: ScrollItemIndex, context: ScrollLayoutContext) -> CGFloat {
        max(0.01, context.lengthProvider(index))
    }

    private func normalize(_ offset: ScrollContentOffset,
                           context: ScrollLayoutContext,
                           preserveEdgeOverscroll: Bool) -> ScrollContentOffset {
        guard context.snapshot.numberOfSections > 0 else { return .zero }

        var index = offset.index
        var currentOffset = offset.offset

        if !hasItem(index, context: context) {
            guard let first = firstIndex(context: context) else { return .zero }
            index = first
            currentOffset = 0
        }

        while currentOffset < 0 {
            guard let previous = previousIndex(before: index, context: context) else {
                if !preserveEdgeOverscroll {
                    currentOffset = 0
                }
                return ScrollContentOffset(index: index, offset: currentOffset)
            }
            currentOffset += itemLength(previous, context: context)
            index = previous
        }

        while true {
            let length = itemLength(index, context: context)
            if currentOffset <= length {
                break
            }
            guard let next = nextIndex(after: index, context: context) else {
                if !preserveEdgeOverscroll {
                    currentOffset = length
                }
                break
            }
            currentOffset -= length
            index = next
        }

        return ScrollContentOffset(index: index, offset: currentOffset)
    }

    private func applyEdgeDampingIfNeeded(delta: CGFloat,
                                          position: CGFloat,
                                          bounds: ScrollBounds,
                                          context: ScrollLayoutContext) -> CGFloat {
        guard context.allowsEdgeBounce else {
            return delta
        }

        let bounceDistance = max(1, context.edgeBounceDistance)

        if delta < 0, position <= bounds.minPosition {
            let overscroll = max(0, bounds.minPosition - position)
            let factor = max(0, 1 - min(overscroll, bounceDistance) / bounceDistance)
            return min(-0.01, delta * factor)
        }

        if delta > 0, position >= bounds.maxPosition {
            let overscroll = max(0, position - bounds.maxPosition)
            let factor = max(0, 1 - min(overscroll, bounceDistance) / bounceDistance)
            return max(0.01, delta * factor)
        }

        return delta
    }

    private func bounds(in context: ScrollLayoutContext) -> ScrollBounds? {
        guard let first = firstIndex(context: context) else { return nil }

        var total: CGFloat = 0
        var current = first
        while true {
            total += itemLength(current, context: context)
            guard let next = nextIndex(after: current, context: context) else { break }
            current = next
        }

        let viewportLength = context.viewportSize.scrollPrimaryLength(axis: axis)
        let leadingInset = context.contentInset.scrollLeadingInset(axis: axis)
        let trailingInset = context.contentInset.scrollTrailingInset(axis: axis)
        let minPosition = -leadingInset
        let maxPosition = max(minPosition, total - viewportLength + trailingInset)
        return ScrollBounds(first: first, last: current, totalLength: total, minPosition: minPosition, maxPosition: maxPosition)
    }

    private func position(of offset: ScrollContentOffset,
                          bounds: ScrollBounds,
                          context: ScrollLayoutContext) -> CGFloat {
        var total = offset.offset
        var current = bounds.first
        while current.compare(offset.index) != .orderedSame {
            total += itemLength(current, context: context)
            guard let next = nextIndex(after: current, context: context) else { break }
            current = next
        }
        return total
    }

    private func contentOffset(from position: CGFloat,
                               bounds: ScrollBounds,
                               context: ScrollLayoutContext) -> ScrollContentOffset {
        if position < 0 {
            return ScrollContentOffset(index: bounds.first, offset: position)
        }
        if position > bounds.totalLength {
            let extra = position - bounds.totalLength
            let base = itemLength(bounds.last, context: context)
            return ScrollContentOffset(index: bounds.last, offset: base + extra)
        }

        var remain = position
        var current = bounds.first
        while true {
            let length = itemLength(current, context: context)
            if remain <= length {
                return ScrollContentOffset(index: current, offset: remain)
            }
            remain -= length
            guard let next = nextIndex(after: current, context: context) else {
                return ScrollContentOffset(index: current, offset: length)
            }
            current = next
        }
    }

    private func hasItem(_ index: ScrollItemIndex, context: ScrollLayoutContext) -> Bool {
        guard index.indexPath.section >= 0, index.indexPath.section < context.snapshot.numberOfSections else {
            return false
        }

        switch index.type {
        case .cell:
            let rowCount = context.snapshot.numberOfItems(in: index.indexPath.section)
            return index.indexPath.row >= 0 && index.indexPath.row < rowCount
        case .header, .footer:
            // Header/footer are considered absent when their length is near zero.
            return context.lengthProvider(index) > context.minimumHeaderFooterLength
        }
    }

    private func firstIndex(context: ScrollLayoutContext) -> ScrollItemIndex? {
        var section = 0
        while section < context.snapshot.numberOfSections {
            let header = ScrollItemIndex(indexPath: IndexPath(row: 0, section: section), type: .header)
            if hasItem(header, context: context) {
                return header
            }

            let rows = context.snapshot.numberOfItems(in: section)
            if rows > 0 {
                return ScrollItemIndex(indexPath: IndexPath(row: 0, section: section), type: .cell)
            }

            let footer = ScrollItemIndex(indexPath: IndexPath(row: max(0, rows - 1), section: section), type: .footer)
            if hasItem(footer, context: context) {
                return footer
            }
            section += 1
        }
        return nil
    }

    private func previousIndex(before index: ScrollItemIndex, context: ScrollLayoutContext) -> ScrollItemIndex? {
        let section = index.indexPath.section
        let rowCount = context.snapshot.numberOfItems(in: section)

        if index.type == .footer, rowCount > 0 {
            return ScrollItemIndex(indexPath: IndexPath(row: rowCount - 1, section: section), type: .cell)
        }

        if index.type == .cell, index.indexPath.row > 0 {
            return ScrollItemIndex(indexPath: IndexPath(row: index.indexPath.row - 1, section: section), type: .cell)
        }

        if index.type != .header {
            let header = ScrollItemIndex(indexPath: IndexPath(row: 0, section: section), type: .header)
            if hasItem(header, context: context) {
                return header
            }
        }

        var preSection = section - 1
        while preSection >= 0 {
            let preRows = context.snapshot.numberOfItems(in: preSection)
            let footer = ScrollItemIndex(indexPath: IndexPath(row: max(0, preRows - 1), section: preSection), type: .footer)
            if hasItem(footer, context: context) {
                return footer
            }
            if preRows > 0 {
                return ScrollItemIndex(indexPath: IndexPath(row: preRows - 1, section: preSection), type: .cell)
            }
            let header = ScrollItemIndex(indexPath: IndexPath(row: 0, section: preSection), type: .header)
            if hasItem(header, context: context) {
                return header
            }
            preSection -= 1
        }

        return nil
    }

    private func nextIndex(after index: ScrollItemIndex, context: ScrollLayoutContext) -> ScrollItemIndex? {
        let section = index.indexPath.section
        let rowCount = context.snapshot.numberOfItems(in: section)

        if index.type == .header, rowCount > 0 {
            return ScrollItemIndex(indexPath: IndexPath(row: 0, section: section), type: .cell)
        }

        if index.type == .cell, index.indexPath.row + 1 < rowCount {
            return ScrollItemIndex(indexPath: IndexPath(row: index.indexPath.row + 1, section: section), type: .cell)
        }

        if index.type != .footer {
            let footer = ScrollItemIndex(indexPath: IndexPath(row: max(0, rowCount - 1), section: section), type: .footer)
            if hasItem(footer, context: context) {
                return footer
            }
        }

        var nextSection = section + 1
        while nextSection < context.snapshot.numberOfSections {
            let header = ScrollItemIndex(indexPath: IndexPath(row: 0, section: nextSection), type: .header)
            if hasItem(header, context: context) {
                return header
            }

            let nextRows = context.snapshot.numberOfItems(in: nextSection)
            if nextRows > 0 {
                return ScrollItemIndex(indexPath: IndexPath(row: 0, section: nextSection), type: .cell)
            }

            let footer = ScrollItemIndex(indexPath: IndexPath(row: max(0, nextRows - 1), section: nextSection), type: .footer)
            if hasItem(footer, context: context) {
                return footer
            }
            nextSection += 1
        }

        return nil
    }
}
