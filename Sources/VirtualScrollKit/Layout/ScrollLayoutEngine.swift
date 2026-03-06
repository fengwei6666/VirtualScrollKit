import UIKit

struct ScrollLayoutContext {
    let axis: ScrollAxis
    let snapshot: ScrollSnapshot
    let viewportSize: CGSize
    let contentInset: UIEdgeInsets
    let minimumHeaderFooterLength: CGFloat
    let lengthProvider: (ScrollItemIndex) -> CGFloat
}

protocol ScrollLayoutEngine: AnyObject {
    var axis: ScrollAxis { get set }
    func clamp(_ offset: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollContentOffset
    func targetOffset(from: ScrollContentOffset, delta: CGFloat, context: ScrollLayoutContext) -> ScrollContentOffset
    func visibleLayout(from: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollVisibleLayoutResult
}

final class LinearScrollLayoutEngine: ScrollLayoutEngine {
    var axis: ScrollAxis

    init(axis: ScrollAxis) {
        self.axis = axis
    }

    func clamp(_ offset: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollContentOffset {
        // Normalize arbitrary offset into a legal (index, localOffset) pair.
        guard context.snapshot.numberOfSections > 0 else { return .zero }

        var index = offset.index
        var currentOffset = offset.offset

        if !hasItem(index, context: context) {
            if let first = firstIndex(context: context) {
                index = first
                currentOffset = 0
            } else {
                return .zero
            }
        }

        while currentOffset < 0, let previous = previousIndex(before: index, context: context) {
            currentOffset += itemLength(previous, context: context)
            index = previous
        }
        if currentOffset < 0 {
            currentOffset = 0
        }

        while true {
            let length = itemLength(index, context: context)
            if currentOffset <= length {
                break
            }
            guard let next = nextIndex(after: index, context: context) else {
                currentOffset = length
                break
            }
            currentOffset -= length
            index = next
        }

        return ScrollContentOffset(index: index, offset: currentOffset)
    }

    func targetOffset(from: ScrollContentOffset, delta: CGFloat, context: ScrollLayoutContext) -> ScrollContentOffset {
        guard abs(delta) > 0.0001 else { return from }
        var index = from.index
        var value = from.offset + delta

        if delta > 0 {
            while true {
                let length = itemLength(index, context: context)
                if value <= length {
                    break
                }
                guard let next = nextIndex(after: index, context: context) else {
                    value = length
                    break
                }
                value -= length
                index = next
            }
        } else {
            while value < 0 {
                guard let previous = previousIndex(before: index, context: context) else {
                    value = 0
                    break
                }
                value += itemLength(previous, context: context)
                index = previous
            }
        }

        return clamp(ScrollContentOffset(index: index, offset: value), context: context)
    }

    func visibleLayout(from: ScrollContentOffset, context: ScrollLayoutContext) -> ScrollVisibleLayoutResult {
        // Build visible attributes by scanning from the resolved anchor index.
        let resolved = clamp(from, context: context)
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
        var reachedEnd = false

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
                reachedEnd = true
                break
            }
            current = next
        }

        let leadingOverscroll = max(0, -resolved.offset - leadingInset)
        let trailingOverscroll = reachedEnd ? max(0, viewportLength - cursor - trailingInset) : 0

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
