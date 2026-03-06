import UIKit

public enum ScrollAxis {
    case vertical
    case horizontal
}

public struct ScrollItemIndex {
    public let indexPath: IndexPath
    public let type: ItemType

    public enum ItemType: Int {
        case header = 0
        case cell
        case footer
    }

    public init(indexPath: IndexPath, type: ItemType) {
        self.indexPath = indexPath
        self.type = type
    }

    public func compare(_ other: ScrollItemIndex) -> ComparisonResult {
        if indexPath.section < other.indexPath.section {
            return .orderedAscending
        }
        if indexPath.section > other.indexPath.section {
            return .orderedDescending
        }

        let typeResult: ComparisonResult =
            type.rawValue < other.type.rawValue ? .orderedAscending :
            type.rawValue > other.type.rawValue ? .orderedDescending :
            .orderedSame
        if typeResult == .orderedSame {
            return indexPath.compare(other.indexPath)
        }
        return typeResult
    }

    public static let `default` = ScrollItemIndex(indexPath: IndexPath(row: 0, section: 0), type: .header)

    public var key: String {
        "\(indexPath.section)_\(type.rawValue)_\(indexPath.row)"
    }
}

public struct ScrollContentOffset {
    public let index: ScrollItemIndex
    public let offset: CGFloat

    public init(index: ScrollItemIndex, offset: CGFloat = 0) {
        self.index = index
        self.offset = offset
    }

    public static let zero = ScrollContentOffset(index: .default, offset: 0)
}

public struct ScrollLayoutAttribute {
    public let index: ScrollItemIndex
    public var frame: CGRect

    public init(index: ScrollItemIndex, frame: CGRect) {
        self.index = index
        self.frame = frame
    }
}

public struct ScrollVisibleLayoutResult {
    public let resolvedOffset: ScrollContentOffset
    public let attributes: [ScrollLayoutAttribute]
    public let indexAtCenter: ScrollItemIndex?
    public let leadingOverscroll: CGFloat
    public let trailingOverscroll: CGFloat
}

extension CGSize {
    func scrollPrimaryLength(axis: ScrollAxis) -> CGFloat {
        switch axis {
        case .vertical:
            return height
        case .horizontal:
            return width
        }
    }
}

extension CGPoint {
    func scrollPrimaryLength(axis: ScrollAxis) -> CGFloat {
        switch axis {
        case .vertical:
            return y
        case .horizontal:
            return x
        }
    }
}

extension UIEdgeInsets {
    func scrollLeadingInset(axis: ScrollAxis) -> CGFloat {
        switch axis {
        case .vertical:
            return self.top
        case .horizontal:
            return self.left
        }
    }

    func scrollTrailingInset(axis: ScrollAxis) -> CGFloat {
        switch axis {
        case .vertical:
            return self.bottom
        case .horizontal:
            return self.right
        }
    }
}
