# TODO

本地优先（Local-First）的个人提醒事项工具，采用 **Go 共享核心 + macOS SwiftUI + Android Jetpack Compose** 全原生架构，整体交互与视觉风格对标 Apple Reminders。

## 核心特性

- **统一提醒事项模型**：内置 **今天 / 计划 / 全部 / 旗标 / 完成** 5 个智能视图、自定义彩色图标列表（`我的列表`）与 `#标签` 体系；支持树形缩进子任务（`parentId`）、工作日与常规周期重复（逾期自动顺延并复制子任务）、多行备注（行内 URL 自动可点击）与图片附件。
- **macOS 原生客户端（SwiftUI）**：
  - 双栏 `NavigationSplitView` + 菜单栏常驻快捷录入浮窗（`MenuBarExtra`）。
  - 行内编辑（支持 `#标签`、`!1/!2/!3`、`今天/明天 HH:mm` 快捷语法）、`◌` 虚线占位行、拖拽重排与拖到侧边栏列表移动、多选批量操作、排序与优先级筛选、浮动 `(i)` 检查器。
  - 纯键盘流（`↑/↓`、`Space` 勾选、`Enter` 编辑、`Tab` 切备注、`⌘[/⌘]` 缩进、`⌘Z` 撤销、`⇧⌘V` 粘贴截图、`⌘K` 命令面板）与系统通知/Dock 角标。
- **Android 原生客户端（Jetpack Compose）**：
  - 以具体任务流（默认「今天」或「全部」，可在设置切换）作为主页面，标题旁展示未完成总数，标题下提供 **今天 / 全部 / 计划 / 旗标** 横向快捷切换胶囊。
  - 分类统计、搜索、自定义列表与标签收纳进左滑抽屉（`ModalNavigationDrawer`），系统返回键始终回到默认任务页再退出。
  - 支持右滑完成（延迟淡出 + 撤销条）、左滑标旗、行内编辑与树形子任务缩进/折叠、排序筛选、底部 `(i)` 检查器与下拉主动同步。
- **对称 P2P 局域网同步与本地安全备份**：
  - 基于 Go Core 的 SQLite + 字段级 LWW 合并 + Tombstone 软删除 + 6 位配对码 HMAC-SHA256 认证 + UDP 局域网发现 + 图片资产去重同步。
  - 每日自动生成 7 天滚动 JSON 快照，双端设置页均支持一键合并恢复，并支持 Markdown 导出与剪贴板 JSON 导入。

## 目录结构

```text
core/       Go 共享核心（SQLite、字段级 LWW 合并、对称 P2P 局域网同步、资产分离、CGo & gomobile 桥接）
macos/      macOS 原生 SwiftUI 客户端
android/    Android 原生 Kotlin Jetpack Compose 客户端
Makefile    统一版本检查、Release 构建与 GitHub 一键发版命令
```

## 构建与发版

```bash
# 检查各端版本号与一致性
make version

# 编译 macOS build/TODO.app（Release）
make macos-app

# 编译 Android Release APK（需安装 gomobile）
make android-release

# 编译并通过 adb 安装 Android Release APK
make install-android

# 打包双端 Release 产物（.dmg + .apk），并自动打 Tag 上传至 GitHub Release
make release v=0.3.2
```
