# VirtualScrollKit

`VirtualScrollKit` is a reusable virtualized scroll container for iOS.

It is designed for scenarios with frequent `reloadData` / incremental inserts where you want stronger control over data/UI consistency than default collection view pipelines.

## Features

- Vertical and horizontal axis
- Continuous and paging scroll modes
- Cell reuse + visible-area rendering
- Coalesced update queue for high-frequency refresh
- Pan conflict handling between container and item subviews
- Effect hook (`ScrollEffectEngine`) for custom item transition effects

## Installation

### Swift Package Manager

Local package:

```swift
.package(path: "../VirtualScrollKit")
```

Remote package (after publishing):

```swift
.package(url: "https://github.com/mbc/VirtualScrollKit.git", from: "0.1.0")
```

### CocoaPods

Local pod:

```ruby
pod 'VirtualScrollKit', :path => '../VirtualScrollKit'
```

Remote pod (after publishing):

```ruby
pod 'VirtualScrollKit', '~> 0.1'
```

## Quick Start

```swift
import VirtualScrollKit

final class DemoVC: UIViewController, VirtualScrollViewDataSource {
    let scrollView = VirtualScrollView(frame: .zero)

    override func viewDidLoad() {
        super.viewDidLoad()
        scrollView.dataSource = self
        scrollView.axis = .vertical
        scrollView.scrollMode = .continuous
        scrollView.register(cellClass: VirtualScrollCell.self, forIdentifier: "Cell")
        view.addSubview(scrollView)
        scrollView.frame = view.bounds
        scrollView.reloadData()
    }

    func numberOfSections(in scrollView: VirtualScrollView) -> Int { 1 }
    func scrollView(_ scrollView: VirtualScrollView, numberOfItemsInSection section: Int) -> Int { 100 }
    func scrollView(_ scrollView: VirtualScrollView, viewFor index: ScrollItemIndex) -> VirtualScrollCell {
        scrollView.dequeueView(index, identifier: "Cell")
    }
    func scrollView(_ scrollView: VirtualScrollView, lengthFor index: ScrollItemIndex) -> CGFloat { 60 }
}
```

## Notes

- This repository is currently local-first for integration and testing.
- Once validated in production, push to GitHub and tag releases for remote SPM/CocoaPods usage.
