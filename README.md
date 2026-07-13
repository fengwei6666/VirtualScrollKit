# VirtualScrollKit

`VirtualScrollKit` 是一个面向 iOS 的高性能虚拟滚动容器，适合阅读器、长列表和高频刷新场景。

它提供可控的布局与物理滚动能力，支持横竖向、连续滚动和分页滚动、边界阻尼/回弹、手势冲突处理和可插拔滚动特效。

## 特性

- 虚拟化渲染：仅渲染可见区域，支持 cell 复用
- 双轴支持：`vertical` / `horizontal`
- 双模式支持：`continuous` / `paging(ScrollPagingConfig)`
- 边界处理：`bounces`、`bounceDistance`、inset 边界
- 动态切换：运行时切换 `axis + scrollMode`，保持当前阅读锚点
- 手势冲突：同轴父子优先级控制 + 自定义冲突决策
- 特效系统：`ScrollEffectEngine` 可插拔，内置常见视觉效果
- 高频更新：`reloadData` 合并调度，减少更新抖动

## 环境要求

- iOS 13.0+
- Swift 5
- Xcode 15+

## 安装

### Swift Package Manager

远程依赖：

```swift
.package(url: "https://github.com/fengwei6666/VirtualScrollKit.git", from: "0.1.0")
```

### CocoaPods

远程 Pod：

```ruby
pod 'VirtualScrollKit', '~> 0.1'
```

## 快速开始

```swift
import UIKit
import VirtualScrollKit

final class DemoCell: VirtualScrollCell {
    static let reuseID = "DemoCell"
    private let label = UILabel()

    required init(index: ScrollItemIndex, identifier: String) {
        super.init(index: index, identifier: identifier)
        addSubview(label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 16, dy: 0)
    }

    func configure(text: String) {
        label.text = text
        backgroundColor = .white
    }
}

final class DemoViewController: UIViewController, VirtualScrollViewDataSource {
    private let scrollView = VirtualScrollView(frame: .zero)

    override func viewDidLoad() {
        super.viewDidLoad()

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.axis = .vertical
        scrollView.scrollMode = .continuous
        scrollView.dataSource = self
        scrollView.register(cellClass: DemoCell.self, forIdentifier: DemoCell.reuseID)
        view.addSubview(scrollView)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scrollView.reloadData()
    }

    func numberOfSections(in scrollView: VirtualScrollView) -> Int { 1 }

    func scrollView(_ scrollView: VirtualScrollView, numberOfItemsInSection section: Int) -> Int { 100 }

    func scrollView(_ scrollView: VirtualScrollView, viewFor index: ScrollItemIndex) -> VirtualScrollCell {
        let cell = scrollView.dequeueView(index, identifier: DemoCell.reuseID) as! DemoCell
        cell.configure(text: "Item \(index.indexPath.row + 1)")
        return cell
    }

    func scrollView(_ scrollView: VirtualScrollView, lengthFor index: ScrollItemIndex) -> CGFloat {
        56
    }
}
```

## 核心 API

- `axis: ScrollAxis`
- `scrollMode: ScrollMode`
- `contentInset: UIEdgeInsets`
- `bounces: Bool`
- `bounceDistance: CGFloat`
- `effectEngine: ScrollEffectEngine`
- `sameAxisPanPriority: SameAxisPanPriority`
- `reloadData()`
- `scrollTo(_:animate:)`
- `switchScrollBehaviorKeepingIndex(axis:mode:)`
- `startAutoScroll(_:)`
- `stopAutoScroll()`

## 动态切换滚动方式

适用于阅读器切换翻页样式，保持当前 index，并将页内偏移归零：

```swift
scrollView.switchScrollBehaviorKeepingIndex(
    axis: .horizontal,
    mode: .paging(.default)
)
```

## 手势冲突处理

### 同轴父子优先级

```swift
scrollView.sameAxisPanPriority = .childFirst  // 或 .parentFirst
```

### 自定义父容器决策

让父容器实现 `VirtualScrollPanConflictResolver`：

```swift
final class ParentScrollView: UIScrollView, VirtualScrollPanConflictResolver {
    var parentShouldHandlePan = false

    func virtualScrollView(_ scrollView: VirtualScrollView, shouldParentHandlePan panGesture: UIPanGestureRecognizer) -> Bool {
        parentShouldHandlePan
    }
}
```

返回 `true` 表示父容器优先处理，返回 `false` 表示子 `VirtualScrollView` 处理。

## 滚动特效

框架内置 5 个效果引擎：

- `NoOpScrollEffectEngine`
- `FadeScaleScrollEffectEngine`
- `StackedCardScrollEffectEngine`
- `CoverFlowScrollEffectEngine`
- `PageFlipScrollEffectEngine`

使用方式：

```swift
scrollView.effectEngine = CoverFlowScrollEffectEngine()
```

你也可以实现 `ScrollEffectEngine` 协议，定制任意动画变换。

## Demo

Demo 工程路径：

`Demo/VirtualScrollDemo/VirtualScrollDemo.xcodeproj`

已包含示例：

- 常规竖向滚动 Demo
- 常规横向滚动 Demo
- 手势冲突处理 Demo
- 滚动特效测试 Demo

## 注意事项

- `reloadData()` 依赖有效的视图尺寸，建议在布局完成后首次调用
- 分页模式下建议确保每个分页项长度与预期页尺寸一致
- 切换特效时建议重置 layer 状态，框架内置引擎已处理

## License

MIT
