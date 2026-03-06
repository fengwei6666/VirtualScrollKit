import Foundation

struct ScrollSectionSnapshot {
    let itemCount: Int
}

struct ScrollSnapshot {
    let version: Int
    let sections: [ScrollSectionSnapshot]

    var numberOfSections: Int {
        sections.count
    }

    func numberOfItems(in section: Int) -> Int {
        guard section >= 0, section < sections.count else { return 0 }
        return sections[section].itemCount
    }

    static let empty = ScrollSnapshot(version: 0, sections: [])
}
