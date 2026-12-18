# ADR-001：原生 iOS 与最低部署版本

状态：Spike 方案，生产目标待定。背景：个人 iPhone 是真实使用入口，Windows 没有 iOS SDK。候选为 SwiftUI、跨平台容器和 Web；选择 SwiftUI，覆盖真实麦克风与系统权限，成本是须借 macOS 构建。Spike 用 iOS 17 部署设置，在 iOS 18.5 模拟器验证，不宣称等于 iOS 17 运行验收。确认手机型号、iOS 和真机可签名后复审生产目标。
