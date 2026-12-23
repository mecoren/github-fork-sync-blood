# github-fork-sync-blood

纯 [Blood](https://bloodlang.org)（v0.0.19）编写的 GitHub Fork 同步桌面应用，功能与参考 GPUI 端（`github-fork-sync`）对齐。

- **应用与业务代码 100% 为 `.blood`**：不新增 Rust、JS、Python 应用代码，不写业务 C shim。
- **传输层**：Blood `pkg/http`（`http.Client` / `http.Client.Reactor`）+ `pkg/tls`（TLS 1.3），在 Blood 内完成 HTTPS/TLS。
- **Windows 集成**：`packages/gfs-win` 通过 `extern service` 直接声明 Win32 API（DPAPI `CryptProtectData`/`CryptUnprotectData`、剪贴板、`ShellExecuteW`、注册表、窗口控制、已安装浏览器枚举），零 C shim。
- **界面宿主**：vendored 的 `pkg/ui`（`pkg/ui/win/shell_win.c`、`pkg/ui/view.blood` 与 `pkg/ui/step.blood` 最小补丁：自绘无边框标题栏 / Snap Layouts / 右键中键投递 / `FieldSpec.masked` / 输入框聚焦时编辑快捷键优先）+ `pkg/ui` Blood 接口；`packages/gfs-win` 与 `ui.ChromeHost` 通过 `GfsPlatform` 服务注入，FakeShell 测试使用内存假实现。
- **零联网取包**：所有依赖（`ui`、`ui.app`、`http`、`http.tls`、`tls`、`tls.io`、`schedule`、`abi`、`verify`）均按 `pkg/...` 路径 vendored 进本仓库。

---

## ⚠️ 必须阅读的安全风险告警

> **Blood 官方明确标注 `pkg/http` 与 `pkg/tls` 为 `pre-alpha`、未经安全审计、禁止用于生产环境。**
>
> 本项目按已确认的设计决策使用这两个包直连 GitHub API（含用户 GitHub Token 的 HTTPS 传输），风险包括但不限于：
>
> 1. **TLS 实现未经审计**：`pkg/tls` 为自实现 TLS 1.3 栈（基于 RustCrypto 原语），虽然调用 Windows 系统根证书存储（`tls.TrustStore.system()`）做服务端证书链验证且不接受 `Accept-Encoding`（不 opaque 解压），但协议实现本身存在未审计风险，Token 有泄露风险。
> 2. **协议与网络限制**：**仅 TLS 1.3**（不支持 TLS 1.2 降级）、**仅 IPv4**、**不支持 HTTP/SOCKS 系统代理**、不支持透明压缩响应。
> 3. **直连网络表现**：在存在 DNS 污染或 GitHub IPv4 被运营商/防火墙部分黑洞的网络中（无代理直连），部分连接会在 `connect_ms=10s` 处超时。应用请求默认超时为 **10s 连接 / 30s 总时长**。
> 4. **可替换性保障**：业务与状态机完全不直接调用 `http`——所有网络访问通过 `gfs_core.GfsHttp` 服务抽象（`send(req)`、`send_many(reqs, max_in_flight)`）注入：
>    - 生产默认实现：`apps/desktop/src/http_live.blood` 的 `GfsHttpLive`（基于 `http.Client`），强制请求目标仅允许 `https://api.github.com` 下的路径（禁止 `//` 开头协议相对路径），防止 Token 被发往非 GitHub 主机；
>    - 离线测试实现：`GfsHttp.Stub` + `GfsHttpStubCtrl` 脚本化路由，单元测试与 FakeShell 测试全部离线运行；
>    - 若未来需要替换传输层（例如换用经审计的 WinHTTP / curl / 外部代理），只需替换 `GfsHttp` 的 Live 实现层，业务代码与测试无需改动。
> 5. **Token 存储安全**：Token 不落明文磁盘。本地 `tokens.dat` 为 Windows DPAPI（`CRYPTPROTECT_UI_FORBIDDEN`、无 entropy、当前 Windows 用户作用域）加密后的原始 blob，内部为紧凑 JSON `{"active_id":...,"tokens":[{"id","name","value"}]}`。写入采用 `tokens.dat.tmp` 临时文件 + 原子替换；解密失败或 JSON 损坏时备份原文件为 `tokens.dat.bak-<unix秒>` 并告警。日志对 Token 做脱敏处理（`ghp_`/`github_pat_` 等前缀掩码与已知 Token 子串替换）。

---

## 目录结构

```text
github-fork-sync-blood/
  workspace.blood               # Blood workspace 成员与能力 grants（无需 package.lock）
  README.md, .gitignore
  resources/theme.json          # 复制自 GPUI 的主题色板与尺寸基准；颜色常量编译进 theme.blood
  packages/gfs-core/            # 纯逻辑：model/format/table/menus/state/store/fixture/github/http_svc + 离线单测
  packages/gfs-win/             # 本地 FFI 包：DPAPI、剪贴板、ShellExecute、注册表、外观与浏览器枚举、DpapiCipher
  apps/desktop/                 # 桌面应用包（gfs-desktop）：platform/platform live、app_state/update、render*、runtime、http_live、theme、main
  pkg/                          # 从 Blood v0.0.19 源码 vendored 的官方包（仅 pkg/ui/win/shell_win.c、view.blood 等有最小补丁）
  scripts/                      # blood-env / check / test / build / run / smoke PowerShell 脚本
  tools/probe/                  # M0 能力探针（HTTP/TLS、GPUI 互通、并发、自绘标题栏与右键宿主）
```

## 环境前置

- 本机已验证 Blood 安装目录：`C:\Develop\env\blood`（含 `bin\blood.exe`、`share\blood\std-store`、`tools\llvm\bin`、`src`、`env.ps1`、`PROVENANCE.txt`）。
- `C:\Develop\env\blood\env.ps1` 会导入 VS 2022 x64 环境并设置 `BLOOD`、`BLOOD_CC`、`PATH`、`NO_COLOR`（脚本会自动点源它）。
- **全部操作离线完成**（无需也不调用 `blood pkg fetch`）。依赖版本固定 `v0.0.19`（`0.0.19 (#ae5c645f)`）。
- 脚本需在 **PowerShell 7+ (`pwsh`)** 中运行。

## 检查、测试、构建与运行

在项目根目录执行：

```powershell
# 静态类型与能力检查（离线）
pwsh -File .\scripts\check.ps1

# 运行单元测试与 FakeShell 测试（全部离线）
pwsh -File .\scripts\test.ps1
# 也可直接针对单个包：
. C:\Develop\env\blood\env.ps1
blood test packages/gfs-core
blood test packages/gfs-win
blood test apps/desktop

# 构建 release 版本 -> dist/github-fork-sync-blood.exe（首次冷构建较慢，分钟级）
pwsh -File .\scripts\build.ps1
# 开发构建（快）
pwsh -File .\scripts\build.ps1 -Dev

# 运行应用（--fixture 离线演示，或使用真实 Token）
.\dist\github-fork-sync-blood.exe --fixture
pwsh -File .\scripts\run.ps1 -AppArgs @("--fixture", "--theme", "dark")

# 界面与数据安全冒烟测试（临时 GFS_CONFIG_DIR，截图到 .screenshots/）
pwsh -File .\scripts\smoke.ps1 -SkipBuild
```

### CLI 参数

| 参数 | 说明 |
|------|------|
| `--fixture` | 启用离线 fixture 数据（500 行、416 个 Fork、演示 Token 仅存内存，模拟加载/检查/同步结果） |
| `--theme <system\|light\|dark>` | 启动覆盖主题（不写回 settings.json） |
| `--page <repos\|tokens\|settings>` | 启动指定页面（不写回 settings.json） |
| `--opaque-window` | 兼容参数（当前 UI 全部表面始终为不透明实色，未启用 DWM Mica） |
| `GFS_CONFIG_DIR`（环境变量） | 覆盖配置目录（`settings.json`、`tokens.dat`） |
| `GFS_LOG_DIR`（环境变量） | 覆盖日志目录（`app.log`） |

## 功能与架构摘要

- **`gfs-core`（纯逻辑，零 UI/FFI 依赖）**
  - `model`/`format`：仓库与状态模型、筛选/排序（稳定 tie-break）、Token 掩码、主页标签、中英文状态文案、相对/绝对时间。
  - `table`/`menus`：列模型、宽度钳制、动态可见列/自适应宽度、列换位、表头/行菜单文案与动作、详情文本、键盘 `step_index` 与 `toggled_detail`。
  - `state`：一比一移植参考端 `Session` 状态机——三页、Token 生命周期、加载/检查/同步、session 代际过滤、勾选与当前视图分离、详情切换/键盘移动、对话框/菜单/Toast（5 秒自动消失、新替旧）、Esc 关闭顺序、设置持久化与列布局、fixture 安装与模拟结果，方法返回 `Effect` 列表。
  - `github`：基于 `GfsHttp` 的分页仓库拉取（<100 停止、上限 100 页）、提交时间 ETag/`If-None-Match`/304 缓存、父仓库回退、compare、merge-upstream、限流/拦截/401/403/404/409/网络/解析错误分类。
  - `store`：settings pretty JSON（字段与参考端一致、损坏备份 `*.bak-<ts>`、原子替换）、vault 紧凑 JSON + DPAPI（`Cipher` 可注入假实现）、`GFS_CONFIG_DIR`/`GFS_LOG_DIR`、日志脱敏。
  - `fixture`：500 行 / 416 Fork / 首 3 个勾选 / 演示 Token（仅内存）。
- **`gfs-win`**：`WinCrypt`（DPAPI）、`WinDesktop`（剪贴板、`ShellExecuteW`、注册表、系统主题/减少动态效果、浏览器枚举）与 `DpapiCipher` 服务层。
- **`gfs-desktop`**
  - `GfsPlatform` 抽象：剪贴板/打开 URL/浏览器枚举/系统外观/窗口几何与自绘标题栏；`PlatformLive` 接真实 FFI，`PlatformFake` 供 FakeShell 测试。
  - `runtime` worker：常驻 worker 线程消费 `RtJob`；Load 通过 `send_many` 按并发补取提交时间；Check 以 `concurrency` 为块大小用 `par_for` 分批并发；Sync 串行且间隔 1100ms（等待期间检测代际并提前退出）；新加载/切换 Token 递增 session 并更新共享代际原子，旧任务/迟到事件全部丢弃。
  - 主循环：`ui.app.Runner` + 30ms `pump` 定时器，主线程 drain 事件并应用状态机，下发任务，同步自绘标题栏 chrome/hits，持久化窗口位置/尺寸/最大化状态（去掉不可见边框后把外框还原为逻辑尺寸，避免每次启动窗口变大）。
  - UI：自绘 48px 标题栏（图标+标题、居中搜索、主题切换、最小化/最大化/关闭，`WM_NCHITTEST` 缩放/拖动/`HTMAXBUTTON`）；184/48 导航 + Token 快速切换；仓库页（页头操作、指标带、Fork/全部 + 状态筛选计数、详情开关、更多菜单、`ui.VList` 虚拟表格、列宽拖动/双击自适应/表头拖拽换位/右键菜单/列显示隐藏/自动宽度/全宽/重置、三态全选、选中强调条、详情栏可滚动+拖动/双击恢复、状态栏）；令牌页（新增/编辑、`FieldSpec.masked` 受控遮蔽、显示切换、当前/设当前/编辑/删除确认）；设置页（皮肤、主题、字号 100/110/125%、并发 2/4/8、外部链接浏览器、关于与安全提示）；覆盖层（对话框、两层上下文菜单、Token 菜单、浏览器菜单、Toast）。
  - 快捷键：`Ctrl+F`、`Ctrl+A`（全选当前可见 Fork）、`Ctrl+B`（详情开关）、`Ctrl+1/2/3`（切页）、`Ctrl+C`/`Ctrl+Shift+C`（复制名称/详情）、`Esc` 逐层关闭浮层；`/` 聚焦搜索与 `Space`/方向/`Home`/`End`/`PageUp`/`PageDown` 详情导航绑定在获得焦点的仓库行上，**避免与搜索框/Token 输入框的编辑按键冲突**（输入框聚焦时编辑键始终优先）。

## 与参考 GPUI 端的数据兼容

- 默认配置目录：`%APPDATA%\github-fork-sync\`（与 GPUI 端共用同一 `settings.json` 和 `tokens.dat`）。
- 默认日志目录：`%LOCALAPPDATA%\github-fork-sync\logs\app.log`。
- `settings.json` 字段与 GPUI `Settings` 一致（含 `theme`、`skin`、`font_scale`、`concurrency`、`nav_expanded`、`details_shown`、`details_width`、`window{x,y,width,height,maximized}`、`start_page`、`repo_table{order,widths,hidden,auto_width,full_width}`、`open_browser`）。未知字段忽略、缺失字段取默认并 clamp；写回保持相同键名、类型与 pretty 格式，不丢失 `skin` 字段。
- `tokens.dat` 与 GPUI 端交叉解密/加密已实测互通（见 M0.3 记录），本端写入的紧凑 JSON 与字段顺序与参考一致；磁盘零明文。
- 所有端到端互通验证均使用临时 `GFS_CONFIG_DIR` / `GFS_LOG_DIR`，不触碰真实用户数据。

## 与 GPUI / 上游 `pkg/ui` 的已知差异清单

1. **HTTP/TLS 层**：`pkg/http`/`pkg/tls` pre-alpha 未审计、TLS 1.3-only、无代理、IPv4-only（见顶部安全告警）。
2. **表格横向访问**：`pkg/ui` 的 `Scroll` 仅纵向滚动，表格**不提供像素级连续横向滚动**；改为自适应列宽（手动设置的列宽优先，剩余非手动列按最小宽度预算自动收缩；窗口较窄时按最小宽度预算自动省略低优先级列，可通过放宽窗口、收起详情栏、调整列宽或“更多/表头菜单”显隐列访问）。
3. **材质**：未启用 DWM Mica（`--opaque-window` 为兼容参数）；窗口画布与浮层均为不透明实色表面（`Style.glass/frost` 不可用），`Skin.Mono` 的圆角/扁平令牌保留。
4. **动效**：页面进入使用 `fade_enter`，按钮/菜单项使用 hover/pressed 样式；未逐帧复刻 GPUI 的分段胶囊滑动、状态图标形变与 wheel glide 滚轮惯性滚动（`WindowSpec.motion` 按系统减少动态效果切换 `Reduced/Full`）。
5. **窗口截图 API**：`pkg/ui` 自带 `WindowHost.screenshot` 在 Windows DirectComposition 路径下因无独立 `target_tex` 返回 0（上游限制）；验收截图由 `scripts/smoke.ps1` 通过 `PrintWindow(PW_RENDERFULLCONTENT)` 抓取窗口内容获得（锁屏会话下同样有效，失败时回退 `CopyFromScreen`）。
6. **菜单定位**：上下文菜单/Token 菜单/浏览器菜单按指针位置（行/表头事件坐标 + 节点矩形换算）或锚点固定位置放置并夹在窗口内，菜单面板使用不透明表面；子菜单位于主菜单右侧并在窗口内夹取。
7. **键盘细节**：窗口级快捷键仅保留带修饰键组合与 Esc；`/`、`Space`、方向/Home/End/PageUp/PageDown 绑定在获得焦点的仓库行（点击行后生效）；`pkg/ui/step.blood` 最小补丁让输入框聚焦时 `Ctrl+A/C/V/X/Z` 等编辑快捷键优先于窗口快捷键，因此不会抢占搜索框与 Token 输入框的编辑键。
8. **窗口原生行为**：自绘边框开启时 `WM_NCCALCSIZE=0`，最大化按钮返回 `HTMAXBUTTON`（Windows 11 Snap Layouts 与单击最大化/还原），空白标题栏 `HTCAPTION`（拖动/双击最大化/还原），搜索框/主题/自绘最小化/关闭按钮为 `HTCLIENT` 并由应用处理；最小化/关闭分别发 `SC_MINIMIZE` / `WM_CLOSE`。开启自绘后应用把外框归一为逻辑目标尺寸，避免 `AdjustWindowRect` 边框导致每次启动尺寸增长。

## 验证记录（本机实测）

工具链：`blood 0.0.19`；`blood new hello && blood test` 通过。宿主补丁后的上游回归（`pkg/ui` FakeShell/引擎测试 114/114、字段测试 49/49）通过。

### M0 能力门槛

| 门槛 | 结果 | 证据 |
|------|------|------|
| M0.1 工具链 | PASS | `blood --version` 输出 `0.0.19`；临时目录 `blood new hello` + `blood test` `passed=1 failed=0` |
| M0.2 HTTP/TLS | PASS（直连环境部分 IPv4 丢包需重试） | `pkg/http` + `pkg/tls` 访问 `https://api.github.com/rate_limit` 200、`/repos/rust-lang/rust` ETag/`If-None-Match` **304 缓存命中**、并发 `send_many(4, 4)` 槽位对应且 404 带响应体、1ms 超时分类 `Timeout`、Windows 根证书校验通过 |
| M0.3 DPAPI 与数据互通 | PASS | Blood 写 `tokens.dat` 由参考端 `VaultStore`（`gfs_ffi.dll`）成功解密且 `name/value` 一致；参考端 `save_token` 写的 `tokens.dat` 由 Blood DPAPI 解密且字段一致；磁盘零明文 |
| M0.4 并发与 UI 响应 | PASS | `scope` + 常驻 worker `fork` + `ui.app.Runner` + `every(30ms)`：后台忙时 UI 持续推进 59 次 tick，旧代际迟到结果被丢弃（`dropped_stale=1`），当前代际结果全部应用 |
| M0.5 自绘标题栏 / Snap Layouts / 右键 / FakeShell | PASS | 真实窗口 `WM_NCHITTEST`：最大化按钮 `HTMAXBUTTON(9)`、空白标题栏 `HTCAPTION(2)`、搜索/最小/关闭 `HTCLIENT(1)`、左边缘 `HTLEFT(10)` 且最大化后不再是 `HTLEFT`；双击标题栏最大化↔还原；右键消息经 `View.on_input` 收到 `ui.Button.Right` 并打开菜单；自绘最小化 `IsIconic=1`；自绘关闭发 `WM_CLOSE` 干净退出；上游测试 114/114 通过 |

### M1–M5 实现与测试

| 项 | 结果 | 证据 |
|----|------|------|
| M1 `gfs-core` | PASS | `blood test packages/gfs-core`：**62 项全部通过**（github 分页/ETag/304/compare/merge/错误分类、format/table/menus/fixture、settings/vault 编解码与原子/备份、FakeCipher、Session 状态机效果/Stale/同步/fixture、列布局、菜单生命周期、详情与复制） |
| M2/M3 应用壳与 UI | PASS | `blood test apps/desktop`：**18 项全部通过**（runtime/http_live/theme + FakeShell：三页渲染、500 行 VList 有界实例化与滚动、表头/行菜单与二级子菜单、对话框、Token 表单 CRUD、设置持久化、列宽拖动/自适应（窄窗/125% 字号自动省略低优先级列）/换位） |
| M2 `gfs-win` | PASS | `blood test packages/gfs-win`：**7 项全部通过**（DPAPI、剪贴板、浏览器枚举/命令行解析、系统外观；锁屏时剪贴板测试按 `[env-skip]` 跳过） |
| M4 运行时 | PASS（真实链路以无效 Token 实测失败路径；成功链路由 Stub 单测覆盖） | 真实应用使用临时 `GFS_CONFIG_DIR` + DPAPI 写入的无效 Token 启动后点击“重新加载”：worker 内 `GfsHttpLive` 真实 HTTPS 请求返回 401，UI 收到 `LoadFailed` 显示 Toast `加载失败：Bad credentials`，日志写入 `WARN gfs-core: load repositories failed: Bad credentials` 且 Token 已脱敏；fixture 模式检查/同步状态变化与 Toast 正确 |
| M5 窗口与交互 | PASS | 真实应用 HitTest：`max=9 blank=2 search=1 theme=1 min=1 close=1 left=10`；双击空白标题栏最大化/还原；右键行/表头菜单在指针处打开、行菜单“复制”二级子菜单位置与复制动作正常；鼠标滚轮滚动虚拟表格；导航 184px↔48px 收起/展开；Token 表单打字（`FieldSpec.masked` 星号遮蔽）并保存成功；`Skin.Mono`+125% 字号布局适配；设置页浏览器菜单枚举到本机浏览器并成功写入 `open_browser`；窗口位置/尺寸/最大化持久化（临时配置目录，1180×760 不随启动增长） |
| 冒烟与截图 | PASS | `scripts/smoke.ps1` 使用临时配置目录运行 `--fixture` 亮/暗主题并生成 `.screenshots/{repos-<theme>-1180x760,repos-<theme>-980x640,tokens-<theme>-1180x760,settings-<theme>-1180x760}.png`；校验 `settings.json` 字段兼容、配置/日志文件无演示 Token 明文 |
| 界面安全/格式 | PASS | `blood check apps/desktop`、`packages/gfs-core`、`packages/gfs-win` 均通过；`GfsHttpLive` 强制仅 `https://api.github.com` 路径；Token 字段使用 `FieldSpec.masked` 与 `gfs_core.mask_token`，日志脱敏；`tokens.dat` 与临时 DPAPI 写入互读验证 |

> 说明：成功同步真实仓库需要有效 GitHub Token，本机未持有测试 Token，因此真实网络链路的成功场景由 `github_tests` / `runtime_tests` / `http_live_tests` 的 Stub 覆盖；失败路径通过真实 HTTPS 请求 401 验证。锁屏（LockApp）期间 Windows 拒绝 `OpenClipboard`，剪贴板自动测试会 `[env-skip]`，解锁后恢复。

复现 M0 探针：

```powershell
. C:\Develop\env\blood\env.ps1
blood build tools/probe -o .build/gfs-probe.exe
.\.build\gfs-probe.exe http      # M0.2
.\.build\gfs-probe.exe interop   # M0.3（需要参考端 target/release/gfs_ffi.dll 已编译存在）
.\.build\gfs-probe.exe conc      # M0.4
.\.build\gfs-probe.exe chrome    # M0.5（弹出真实窗口自动验证后自关闭）

# 注意：若执行测试时 Windows 会话处于锁屏（LockApp 前台），Windows 安全策略会对所有进程拒绝 OpenClipboard
# （GetLastError = 5），gfs-win 的剪贴板测试会打印 [env-skip] 跳过并在解锁后执行严格往返断言。
```
