import UIKit

final class ScrollRenderEngine {
    private var registeredClass: [String: VirtualScrollCell.Type] = [:]
    private var dequeueItemViews: [String: [VirtualScrollCell]] = [:]
    private(set) var visibleCells: [String: VirtualScrollCell] = [:]

    func register(cellClass: VirtualScrollCell.Type, forIdentifier identifier: String) {
        registeredClass[identifier] = cellClass
    }

    func dequeue(index: ScrollItemIndex, identifier: String) -> VirtualScrollCell {
        if var group = dequeueItemViews[identifier], let one = group.popLast() {
            one.updateIndex(index)
            dequeueItemViews[identifier] = group
            return one
        }

        guard let cellClass = registeredClass[identifier] else {
            assertionFailure("cell must be registered first")
            return VirtualScrollCell(index: index, identifier: identifier)
        }

        let view = cellClass.init(index: index, identifier: identifier)
        view.translatesAutoresizingMaskIntoConstraints = true
        return view
    }

    func recycle(_ view: VirtualScrollCell) {
        var group = dequeueItemViews[view.identifier] ?? []
        group.append(view)
        dequeueItemViews[view.identifier] = group
        view.removeFromSuperview()
    }

    func clearVisibleCells() {
        let values = Array(visibleCells.values)
        values.forEach { recycle($0) }
        visibleCells.removeAll(keepingCapacity: true)
    }

    func visibleCell(for index: ScrollItemIndex) -> VirtualScrollCell? {
        visibleCells[index.key]
    }

    func visibleCell(at point: CGPoint) -> VirtualScrollCell? {
        visibleCells.values.first { $0.frame.contains(point) }
    }

    func render(attributes: [ScrollLayoutAttribute],
                in containerView: UIView,
                makeCell: (ScrollItemIndex) -> VirtualScrollCell) {
        // Diff old/new visible sets by key to minimize view churn.
        let oldVisible = visibleCells
        visibleCells.removeAll(keepingCapacity: true)
        var remain = oldVisible
        var newCells: [VirtualScrollCell] = []

        for attribute in attributes {
            let key = attribute.index.key
            let cell: VirtualScrollCell
            if let existing = remain.removeValue(forKey: key) {
                cell = existing
            } else {
                cell = makeCell(attribute.index)
                newCells.append(cell)
            }

            cell.updateIndex(attribute.index)
            cell.frame = attribute.frame
            visibleCells[key] = cell
        }

        if !newCells.isEmpty {
            // Disable implicit animations for frame-only layout updates.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            newCells.forEach { containerView.addSubview($0) }
            CATransaction.commit()
        }

        if !remain.isEmpty {
            // Any old visible cell not reused in this frame goes back to pool.
            remain.values.forEach { recycle($0) }
        }
    }
}
