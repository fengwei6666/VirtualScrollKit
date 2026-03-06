import UIKit

open class VirtualScrollCell: UIView {
    public private(set) var index: ScrollItemIndex = .default
    public let identifier: String

    public required init(index: ScrollItemIndex, identifier: String) {
        self.index = index
        self.identifier = identifier
        super.init(frame: .zero)
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func updateIndex(_ index: ScrollItemIndex) {
        self.index = index
    }
}

public protocol VirtualScrollViewDataSource: AnyObject {
    func numberOfSections(in scrollView: VirtualScrollView) -> Int
    func scrollView(_ scrollView: VirtualScrollView, numberOfItemsInSection section: Int) -> Int
    func scrollView(_ scrollView: VirtualScrollView, viewFor index: ScrollItemIndex) -> VirtualScrollCell
    func scrollView(_ scrollView: VirtualScrollView, lengthFor index: ScrollItemIndex) -> CGFloat
}

public protocol VirtualScrollViewDelegate: AnyObject {
    func scrollViewWillBeginDragging(_ scrollView: VirtualScrollView)
    func scrollViewDidEndDragging(_ scrollView: VirtualScrollView, willDecelerate decelerate: Bool)
    func scrollViewDidEndDecelerating(_ scrollView: VirtualScrollView)
    func scrollViewDidScroll(_ scrollView: VirtualScrollView)
    func scrollViewDidEndScrollAnimation(_ scrollView: VirtualScrollView)
    func scrollViewDidChangeIndex(_ scrollView: VirtualScrollView, oldIndex: ScrollItemIndex, newIndex: ScrollItemIndex)
    func scrollViewDidAutoScrollToEnd(_ scrollView: VirtualScrollView)
}

/// Optional hook for item subviews that need to override pan conflict behavior.
/// Return false when the touched subview wants to keep the pan exclusively.
public protocol VirtualScrollPanConflictResolver: AnyObject {
    func virtualScrollView(_ scrollView: VirtualScrollView, shouldParentHandlePan panGesture: UIPanGestureRecognizer) -> Bool
}

public extension VirtualScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: VirtualScrollView) {}
    func scrollViewDidEndDragging(_ scrollView: VirtualScrollView, willDecelerate decelerate: Bool) {}
    func scrollViewDidEndDecelerating(_ scrollView: VirtualScrollView) {}
    func scrollViewDidScroll(_ scrollView: VirtualScrollView) {}
    func scrollViewDidEndScrollAnimation(_ scrollView: VirtualScrollView) {}
    func scrollViewDidChangeIndex(_ scrollView: VirtualScrollView, oldIndex: ScrollItemIndex, newIndex: ScrollItemIndex) {}
    func scrollViewDidAutoScrollToEnd(_ scrollView: VirtualScrollView) {}
}
