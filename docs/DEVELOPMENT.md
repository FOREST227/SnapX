# 开发与构建

[返回项目首页](../README.md)

## 从源码构建

需要 **Swift 6.2+** 和相应 macOS SDK。建议安装完整 Xcode；构建脚本会优先使用 `/Applications/Xcode.app` 中的开发工具。macOS 主程序通过 Swift Package Manager 构建，无第三方包依赖。

```bash
git clone https://github.com/FOREST227/SnapX.git
cd SnapX

# 编译开发版本
swift build
```

### 本机长期使用：固定签名

```bash
# 首次创建或复用本机代码签名证书
bash Scripts/setup_local_signing.sh

# 构建、自动关闭旧版 SnapX、备份旧版、替换安装并重新启动
bash Scripts/install_local.sh
```

安装脚本默认选择当前 Mac 的架构，固定安装到 `/Applications/SnapX.app`。也可以只生成应用包：

```bash
bash Scripts/build_app.sh arm64
bash Scripts/build_app.sh x86_64
bash Scripts/build_app.sh universal
```

产物位于 `Build/SnapX-<架构>.app`；不传架构参数时默认生成通用版。

本机签名使用钥匙串中的 `SnapX Dev` 证书，公开证书与指纹保存在 `~/Library/Application Support/SnapX/Signing/`，私钥保存在登录钥匙串。脚本会复用同一身份；找不到原身份时直接报错，不会悄悄退回临时签名。

切换签名后通常需要重新授权一次。之后复用同一证书、Bundle ID 和安装位置，可改善重复构建后的权限保留，但不能免除 macOS 自身要求的再次确认。请保留原证书和私钥；重新生成同名证书并不等于保留原身份。

旧版安装备份保存在 `~/Library/Application Support/SnapX/InstallBackups/`。

### 临时签名构建

仅需生成与 GitHub 发布方式一致的临时签名包时，可显式指定：

```bash
SNAPX_SIGNING_MODE=adhoc bash Scripts/build_app.sh universal
```

GitHub 发布包不包含本机私钥。用临时签名包覆盖固定签名包，会改变应用签名身份，可能需要重新授权。

### 运行测试

```bash
# 只构建，不运行应用测试：
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --build-tests -Xswiftc -DSNAPX_ISOLATED_TESTS
python3 Scripts/check_boundaries.py
# 全量执行仅限隔离的托管 macOS 运行器：
bash Scripts/isolated_ci.sh
bash Tests/local_signing.sh
bash Tests/universal_build.sh

# 已配置固定签名并生成 arm64 应用包后，可验证签名身份稳定性
bash Tests/signing_identity.sh
```

Swift 测试包含快捷键、冻结与裁剪、首次点击、撤销重做、主题、布局和文字对比度检查；部分测试需要 macOS 图形会话。使用完整 Xcode 时，可通过 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` 指定工具路径。

## 项目结构

| 路径 | 内容 |
| --- | --- |
| `Sources/SnapX/` | macOS 应用、截图流程、编辑器、菜单栏和设置 |
| `Tests/` | Swift 回归测试与构建、签名脚本检查 |
| `Scripts/` | 构建、本机签名、安装及辅助工具 |
| `Packaging/` | 应用元数据、图标、音效和安装说明 |
| `release/` | 各版本发布说明 |
| `.github/workflows/` | 测试、构建和发布流程 |
| `Windows/` | Windows 适配工程 |

## 仓库内容约定

仓库保留应用源码、测试、构建脚本、打包资源、用户与开发文档，以及版本更新说明。DMG、ZIP 等发布安装包放在 [GitHub Releases](https://github.com/FOREST227/SnapX/releases)，不重复提交到源码目录。

本机 AI 工具配置、设计上下文和个人工作记录保持本地使用，不纳入版本控制。Windows 适配状态和构建方式集中记录在 [Windows/README.md](../Windows/README.md)。

## 发布流程

先在 PR 通过只读 CI。应用与测试均使用完整 Xcode；普通测试仓不得拥有用户目录，测试只允许唯一临时根，禁止在常用账户运行原版全套测试。CI 需验证隔离哨兵，保存测试结果，在同一 commit 上检查三种架构、签名、符号和版本。手动触发的发布流程只产生草稿；正式分发仍需授权、实机验证和签名审核。

## 许可说明

原项目说明标注为 MIT；当前仓库尚未附带独立的 `LICENSE` 文件。

## 重新生成应用图标

`Packaging/AppIcon.svg` 是可编辑的图标源文件。安装 librsvg 后运行：

```bash
brew install librsvg
python3 Scripts/generate_app_icon.py
```

脚本生成 README 使用的 PNG、全部 macOS iconset 尺寸与 `AppIcon.icns`。普通构建直接使用仓库中已生成的资源，不需要安装图标渲染工具。

## M6 历史一致性与快照验收
- 仅测试环境使用合成目录。HistoryDisk 的锁文件和策略文件位于历史目录的同一父目录，擦除内容时保留它们以保证旧授权不会复活。任何需要写盘的客户端都必须使用同一提交接口。未遵循此协议的旧版不能混跑。
- Tests/Probes/HistoryPeer.swift 覆盖真正的双进程并发。独立 CI 中的 Scripts/synthetic_checks.sh 同时验证延迟编码与放大镜。HistoryDiskTests 另测撤销、失败与事务恢复。不要将真实历史作为夹具。
- 自动 PNG 检查先解码输出并按区域检查对比细节。菜单是 SwiftUI 前景内容，OCR 是文字视口；不代表原生控件与玻璃合成已通过。发布前还要检查真实合成窗口，不能把离屏 PNG 作为完整的视觉金样。

## M7 本机性能验收
- 使用完整 Xcode 执行 bash Scripts/benchmark_interaction.sh，仅编译合成基准程序；在隔离验收环境中执行输出的程序。它不运行应用入口，不采集桌面。每个版本使用相同输入，交替顺序分别测五轮，比较各轮 P95 的中位数。时间以纳秒输出，RSS 以 KiB 输出，计时区间不包含日志和排序。
- 基准涵盖合成 4K 帧、2× 放大镜、移动/重复拖动、注入帧裁切及取消、925 次追加与撤销、600 次视图释放。单屏/双屏是注入的显示 ID，不替代 ScreenCaptureKit、真实热键、刷新率、窗口服务器和外接屏端到端验收。
- 主执行域只在图像或源像素变化时重新取色；位置和翻转独立更新。普通追加使用增量撤销，裁切、替换及移除仍用完整快照。检查撤销/重做顺序和身份，不通过削减历史长度改善数据。

## M8 界面回归
- VisualPolishTests 覆盖原图复制时机、批量钉图反馈、尺寸搜索、贴图控件分级、标注色名、工具栏尺寸及选区辅助信息避让。自动测试不能替代真实窗口检查。
- 用合成图片分别检查标准深色、窄版浅色：菜单主操作与确认；右上角拖动时放大镜和尺寸标签；工具切换与遮盖；128×88 贴图的更多菜单；600 宽历史的批量操作；320 宽设置的流程与四种边框。另查减少透明度、增强对比度、减少动态效果与辅助功能朗读。不要用个人截图或系统剪贴板作测试夹具。

## M9 发布候选验收
- ReleaseJourneyTests 使用注入帧、会话历史和独立粘贴板，覆盖两种截图时机下的裁切、标注、撤销重做、原图替换、导出与移除，以及取消后不采集。不要把测试输入改成用户真实数据。
- 420、620 宽度及深浅外观均检查 OCR：复制全部不折行，失败后明确提示重试；切换排版时剪贴板保持不变，行数与字符数随预览更新。每次手动复制或重试只写入一次。多个相同码值按行区分。验收时用测试窗口模拟写入失败，再检查重试、合并、单个码值和辅助功能标签。
- 选区轮廓渲染后由 updateLoupe 统一定位提示；新渲染使定位缓存失效，镜头单独移动仍需要避让。性能须用相同输入、交替顺序实测，不以合成数据代替物理多屏和真实授权流程。
- 本地临时签名、正式签名与公证分别核验，检查解包后应用、双架构和调试符号。没有正式签名、公证和真实设备验收记录时不标记为正式发布。

## M10 交互与发布门槛
- 完整 Xcode 环境下，隔离 CI 的测试和 Release 编译把 Swift 警告视作错误。PerformanceGuardTests 查编辑器通知、撤销身份、裁切快照边界、连续拖动和标签首次显示前的最新值。
- 追加标注在撤销栈只保存标识；撤销时将载荷移至重做栈。文档 revision 是单编辑器内的递增序号，不用于跨窗口比较或持久化。变更必须使未完成的提字结果失效。
- 只合并不改变选区、修饰键或平移语义的重复拖动。同宽数字在布局前提交最新文本。事件处理耗时应与强制布局耗时分别测量，不把事件微基准当成上屏延迟。
- 从项目根目录运行 bash Scripts/verify_bundle.sh 验证本地架构、符号与签名。准备分发时，对完成正式签名和公证装订的三套应用再运行 bash Scripts/verify_bundle.sh --distribution。退出 78 表示正式签名或运行时条件不满足。临时签名只供测试，不得将本地验证结果写作正式发布。
- 现有 Actions 只构建临时签名草稿。另需核对最终下载件、真实升级路径、系统授权、全局快捷键、VoiceOver 与物理多屏。不要将开发环境签名文件或凭据纳入源码包。
