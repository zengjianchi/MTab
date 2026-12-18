<div align="center">
  <img src="assets/app_icon.png" width="96" height="96" alt="MTab Icon" />
  <h1>MTab</h1>
  <p>macOS 原生多标签窗口管理工具：把任意独立窗口（游戏多开、微信、QQ、钉钉等）收纳进多组标签栏，像浏览器一样用 <code>Control + Tab</code> 瞬切。</p>
</div>

---

## 核心特性

- **通用跨应用标签化**：不局限于同进程窗口，可将微信、QQ、钉钉、浏览器、模拟器或游戏多开（如 Highball 启动的梦幻西游）任意混编或分组管理。
- **保留原始窗口尺寸**：切换标签时不强行拉伸游戏或固定分辨率窗口，外框自动贴合当前激活窗口尺寸。
- **多标签组并行**：可同时创建多个独立标签组（例如一组放游戏多开，另一组放日常通讯软件），互不干扰。
- **多种收纳方式**：
  - **拖入标签栏 / 空组卡片**：拖动任意窗口到 MTab 区域松手即收纳。
  - **`⌘` + 拖窗叠并**：按住 `Command` 把任意窗口直接拖到另一个窗口上松手，立即合并为标签组。
  - **快捷键收纳**：聚焦目标窗口后按 `⌥⌘T` 一键收入当前标签组。
  - **`+` 窗口列表**：点击标签栏 `+` 按钮从当前在屏窗口列表搜索添加。
- **浏览器式流畅交互**：
  - 焦点在标签组内时支持 `⌃Tab` / `⌃⇧Tab` 循环切换与 `⌃1`~`⌃9` 直切指定标签；离开组外自动交还系统原有快捷键，不抢占 Chrome / VS Code。
  - 标签栏支持平滑弹性拖拽重排，上下拖出 `48pt` 或点击 `✕` 即可移出分组（**不会关闭原应用窗口**）。
- **零进程注入**：仅通过 macOS 官方辅助功能 API（`AXUIElement`）与 `CGEventTap` 实现，不注入目标进程，不触发游戏反作弊（仅在检查更新时请求 GitHub Releases，不上传任何本地数据）。
- **应用内一键更新**：支持在状态栏或标签栏 `•••` 菜单检查 GitHub Releases 新版本，应用内自动下载并重启完成升级。
- **角落瞬藏切换**：非当前标签会自动停靠到屏幕外角隐藏，0 动画瞬切且同进程多开也可单窗独立隐藏。

---

## 快捷键与手势

| 操作 | 快捷键 / 手势 | 说明 |
| --- | --- | --- |
| 切换上/下标签 | `Control + Tab` / `Control + Shift + Tab` | 仅焦点在组内时生效 |
| 直切第 1~9 个标签 | `Control + 1` ~ `Control + 9` | 仅焦点在组内时生效 |
| 收纳当前焦点窗口 | `Option + Command + T`（`⌥⌘T`） | 加入最近激活的标签组 |
| 新建标签组 | `Option + Command + N`（`⌥⌘N`） | 或点击顶栏窗口图标 / 右键 Dock 图标 |
| 快捷叠窗成组 | 按住 `Command` 拖动窗口到另一窗口上松手 | 无需先建空卡片 |
| 调整标签顺序 | 横向拖动标签 | 水平轨道跟手拖拽 + 弹簧让位动画 |
| 移出标签组 | 点击标签 `✕` 或右键移出 | 恢复独立窗口，不退出原软件 |
| 移动整组窗口 | 按住标签栏抓手或空白处拖动 | 同步拖动外框与组内窗口 |

---

## 安装使用

### 方式一：从 GitHub Releases 下载（推荐）

1. 前往仓库右侧 **Releases** 页面下载最新的 `MTab-1.0.2-macOS.dmg`（或 `.zip`）。
2. 双击 `.dmg` 将 `MTab.app` 拖入 **应用程序（Applications）** 文件夹。
3. 由于开源发布包未经过 Apple 公证，首次打开如提示“无法验证开发者”，请在终端运行一次：
   ```bash
   xattr -dr com.apple.quarantine /Applications/MTab.app
   ```
   然后即可正常打开使用。

---

## 环境要求与源码构建

- **系统要求**：macOS 14.0+（Apple Silicon / Intel）
- **工具链**：Xcode 15+ / Swift 5.10+

### 1. 运行单元测试

```bash
swift test
```

### 2. 打包 `.app`、`.dmg` 与 `.zip`

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh release 1.0.2

# 安装到应用程序目录
rm -rf /Applications/MTab.app
ditto dist/MTab.app /Applications/MTab.app
open /Applications/MTab.app
```

> 打包脚本会自动检测本机钥匙串中的 `Apple Development` 证书进行签名；若无开发证书则自动回退为 ad-hoc 签名。使用固定开发证书签名后，后续重新编译更新不会丢失系统权限。

### 3. 首次授权说明

首次启动后请在系统设置中勾选 **MTab**：
- **macOS 新版中文界面**：`系统设置 → 隐私与安全性 → 设备控制和数据访问`
- **旧版 macOS 中文界面**：`系统设置 → 隐私与安全性 → 辅助功能`

若此前安装过临时签名版本且勾选后仍弹出引导窗，请先在列表中选中 `MTab` 点击左下角 **`-`** 删除旧记录，再点 **`+`** 重新添加 `/Applications/MTab.app`。

---

## 已知边界（macOS 系统机制限制）

1. **全屏模式（独立 Space）**：处于 macOS 原生全屏状态的窗口无法被外框接管，需在普通窗口模式下使用。
2. **跨桌面（Spaces）拖拽**：由于 macOS 未提供公开的跨 Space 搬运其他应用窗口的接口，在调度中心中无法一次性将整组内隐藏的其余应用窗口随当前窗口拖往其他桌面。
3. **跨进程渲染隔离**：macOS 不支持类似 Windows `SetParent` 的跨进程视图嵌入，MTab 通过紧贴目标窗口的外框与顶栏实现多标签管理，高速拖动时外部窗口会按自身进程重绘频率同步跟随。

---

## 目录结构

```text
MTab/
├── Package.swift
├── assets/
│   └── app_icon.png                 # 应用图标源图
├── scripts/
│   ├── build_app.sh                 # 编译、生成 .icns、组装与签名 MTab.app
│   └── generate_icon.swift          # 程序化图标备用生成器
├── Sources/
│   ├── MTabCore/                    # 核心模型、坐标几何、辅助功能与全局事件服务
│   │   ├── Models/
│   │   ├── Services/
│   │   └── Utilities/
│   └── MTab/                        # AppKit / SwiftUI 宿主窗口、悬浮栏与管理逻辑
│       ├── App/
│       ├── Managers/
│       └── UI/
└── Tests/
    └── MTabCoreTests/               # 坐标换算、多屏角落停靠与标签逻辑单元测试
```
