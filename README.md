# 大白标注

大白标注是一款 iPhone 上的轻量标注 App。它让你直接在手机上用手指轻松标注文件和标注图片，适合给照片、截图、题目图片、资料图片快速添加箭头、圈注和文字说明。

## 功能亮点

- 从系统相册、图片文件或其他 App 的分享菜单导入图片
- 用手指添加箭头、圈注和文字标注
- 支持文本框拖动、双指缩放和移动
- 自动把标注文本放在更合适的空白区域
- 支持撤销、参数记忆、PNG 导出和保存到系统相册
- 提供 Share Extension，可从其他 App 分享图片到大白标注后继续编辑

## 项目结构

- `Dabaibiaozhu/`：主 App，SwiftUI 实现编辑器、导入、导出和标注逻辑
- `DabaibiaozhuShareExtension/`：分享扩展，负责接收图片并通过 App Group 交给主 App
- `Dabaibiaozhu.xcodeproj/`：Xcode 工程

## 本地运行

1. 使用 Xcode 16 或更新版本打开 `Dabaibiaozhu.xcodeproj`。
2. 选择 `Dabaibiaozhu` scheme。
3. 使用 iOS 18.0 或更新版本的模拟器/真机运行。

Share Extension 和主 App 使用同一个 App Group。真机运行前，需要在 Apple Developer 账号中配置对应的 App Group 和 Bundle ID capability。

