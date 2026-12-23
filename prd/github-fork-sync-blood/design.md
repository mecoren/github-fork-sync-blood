# 设计文档：纯 Blood 重写 GitHub Fork Sync（`github-fork-sync-blood`）

## 1. 关键技术决策与理由

1. **包划分**：
   - `packages/gfs-core`（包名 `gfs-core`，namespace `gfs_core`）：纯业务逻辑（模型、`format` 文案时间、`table`/`menus` 列与菜单纯变换、`state` 对应 `gfs-session::Session` 状态机返回 `Effect` 列表、`github` 基于 `GfsHttp` 抽象、`store` settings/vault 编解码与原子落盘、`fixture` 离线数据）。零 `http`/`ui`/FFI 依赖，保证测试秒级编译且 100% 离线。
   - `packages/gfs-win`（namespace `gfs_win`）：本地 Win32 FFI 包（`WinCrypt`/`WinDesktop` extern service + `DpapiCipher` 服务层）。所有指针参数用 `u64` 标量或 `@ptr` 切片传递，DPAPI 的 `DATA_BLOB` 结构体通过 `LocalAlloc` C 堆 + `RtlMoveMemory` 读写，**零 C shim、零 `std.Unsafe` 依赖**即可在普通模块使用（仅测试/外部进程函数指针探针在 `tools/probe` 的 `ffi` 根使用 `std.Unsafe`）。
   - `apps/desktop`（包名 `gfs-desktop`，namespace `gfs_desktop`）：应用层。包含 `GfsHttpLive`（基于 `http.Client` 的 `GfsHttp` Live 实现）、主题 `Palette`/`ShapeTokens`（编译进 `theme.blood`，常亮/常暗/Mono 皮肤 + 系统跟随 + 字号缩放）、运行时 worker 与 UI 渲染。
   - `tools/probe`：M0 探针入口（HTTP/TLS、与 GPUI `gfs_ffi.dll` 双向互通、并发与代际、自绘窗口与右键自动化）。

2. **依赖注入与服务抽象**：
   - `GfsHttp`（`send` + `send_many`）承载所有 GitHub 请求；离线测试注入 `GfsHttp.Stub`（伴随控制服务 `GfsHttpStubCtrl` 注册路由与检查请求记录）。
   - `Cipher` 服务承载 vault 加解密：真实环境注入 `gfs_win.DpapiCipher`（包装 `WinCrypt`），离线测试注入可注入故障的 `FakeCipher`。
   - 安全收敛：`GfsHttpLive` 强制只允许 `api.github.com` 绝对路径（禁止 `//` 开头），防止 Token 发往其他主机；请求固定带 `Accept: application/vnd.github+json`、`X-GitHub-Api-Version: 2022-11-28`、`User-Agent`、`Bearer`，不发 `Accept-Encoding`；超时 10s 连接 / 30s 总时长；错误信息绝不回显请求头中的 Token。

3. **线程模型与并发运行时**：
   - `main` 根部 `provide` 宿主服务并进入 `scope`，`fork` 一个常驻 worker，主线程运行 `ui.app.Runner`。
   - 通过 `std.sync.Channel` 双向传递 Job / AppEvent（`Channel` 可安全跨线程借用），UI 用 `Shell.every(约 30–50ms)` 定时批量 `Channel.drain` 取事件并按 `session` 代际应用。
   - `std.sys.Host` 因含非 `shareable` 服务只能用于主根；worker `fork` 内 `provide` 各 `shareable` 的 `std.sys.*.Live` 层 + `http.DnsLookup` + `http.Client.Reactor` + `GfsHttpLive`（M0.4 已实测 worker 内 HTTPS 与 DPAPI 不阻塞 UI `every` 定时器）。
   - 加载/检查按设置并发（2/4/8）分块执行并逐块/逐行上报；同步**串行**且间隔 1100ms；切换 Token/重新加载时递增 session，旧代际事件在 UI 与状态机双层丢弃。

4. **自绘标题栏与右键宿主补丁（最小范围，集中在 `pkg/ui/win/shell_win.c` 与少量 Blood 声明）**：
   - `WinShell` 增加 `custom_chrome` 与标题栏高度、按钮矩形、交互命中矩形数组字段；新增 `pkg/ui/chrome.blood`（`ui.ChromeHost` extern service，符号名 `blood_ui_chrome_*` 落在 `pkg/ui` 既有 `"blood_ui_*"` FFI 白名单内）。
   - `WM_NCCALCSIZE` 返回 0 去掉系统标题栏；`WM_NCHITTEST` 处理四边缩放热区（最大化时禁用）、`HTMAXBUTTON`（原生支持 Windows 11 Snap Layouts 弹层与最大化/还原）、`HTCAPTION` 空白拖动区（原生支持拖动、Aero Snap、双击最大化）与 `HTCLIENT`（搜索框、主题按钮、自绘最小化/关闭按钮，保证 Blood 收到 hover 与点击）。
   - `WM_GETMINMAXINFO` 在自绘边框下把最大化矩形限制在显示器 `rcWork` 工作区内（避免遮挡任务栏）。
   - `WM_NCMOUSEMOVE` 在非客户区转发 `EV_MOVE`，保证鼠标移入 `HTMAXBUTTON` 区域时最大化按钮 hover 仍更新。
   - 左/右/中键按下与抬起统一在 `mods` bits 16..17 编码按键身份（`BUTTON_SHIFT=16`），Blood 侧已有 `button_from_mods` 解码为 `ui.Button.Right/Middle` 并路由给 `View.on_input`（非左键不会误触 click/drag）。
   - Token 遮蔽使用 `FieldSpec.masked` 最小补丁（显示与 a11y 为等字节长掩码，内部编辑状态、光标字节偏移与 `FieldChange` 值保持真实 Token），避免截屏/无障碍朗读泄露 Token。

5. **表格横向访问与样式**：
   - 颜色常量（Default/Mono 色板及圆角令牌）编译进 `theme.blood`（与 `resources/theme.json` 一致），`font_scale` 乘在字号上。
   - 使用 `ui.VList` 虚拟滚动；由于 `pkg/ui` 的 `Scroll` 仅纵向，横向通过列宽自适应、隐藏/恢复、顺序重排和名称列吸收剩余宽度实现。

## 2. 实现步骤（里程碑 ≤5 步主线）

1. M0 工具链验证与五项能力门槛探针（已完成并全部通过）。
2. M1 实现 `gfs-core` 全部纯逻辑模块与离线单测（`GfsHttp.Stub` / `FakeCipher`），并集成 `state.blood`（`Session` 状态机）。
3. M2/M3 实现 `gfs-win` 集成、`GfsHttpLive`、worker 运行时、主题/字体缩放、自绘标题栏/导航/三页/表格/列/菜单/详情/对话框/Toast、CLI 参数与 FakeShell 测试（含 500 行有界实例化测试）。
4. M4 打通真实运行时任务链路、取消与代际过滤、fixture 模拟、窗口几何持久化与设置/token 持久化，用临时 `GFS_CONFIG_DIR` 与 GPUI 交叉验证。
5. M5 完成系统主题/减少动态效果/浏览器枚举/a11y/动效收尾、脚本（`check`/`test`/`build`/`run`/`smoke`）与 release 构建、亮暗主题双尺寸截图核对与 README 差异/安全记录。

## 3. 预期边界条件与风险

- **传输层风险（最高优先级明示）**：`pkg/http`、`pkg/tls` pre-alpha 未审计，TLS 1.3-only、无代理、IPv4-only。本机直连 GitHub 存在 DNS 污染 IPv4 黑洞导致个别请求 `connect_ms=10s` 超时——运行时需对网络/超时类瞬时失败在任务层合理处理并向用户清晰呈现，同时 `GfsHttp` 抽象保留后续替换为 WinHTTP/curl 的能力。
- **宿主补丁回归风险**：补丁集中在 `shell_win.c` 的消息分支新增与 `FieldSpec.masked` 字段新增（默认关闭），已用上游 FakeShell 测试 114/114 与字段测试 49/49 回归验证。
- **横向滚动差异**：无像素级连续横向滚动，用列自适应与隐藏/换位规避（README 差异清单明示）。
- **会话锁屏限制**：Windows 锁屏（LockApp 前台）时 OS 拒绝一切剪贴板打开请求（`ERROR_ACCESS_DENIED`），解锁后自动恢复。
