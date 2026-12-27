# Codex Quota Float · Codex 额度悬浮窗

[**下载 Mac 通用版 ↓**](https://github.com/daoge-ai/codex-quota-float/releases/latest/download/CodexQuotaFloat.zip) · [发布记录与 SHA-256](https://github.com/daoge-ai/codex-quota-float/releases/latest) · [MIT 许可](LICENSE)

在 Mac 屏幕右上角看 Codex **剩余百分比、进度条和下次重置时间**。切回 Codex，悬浮窗显示在上方；切到其他应用，它就隐藏。原生 Swift，默认 68 × 68 点，位置和尺寸会记住。

**系统要求：** macOS 14 或更高版本，Intel 或 Apple 芯片。需要使用 ChatGPT 账号登录 Codex，且本机有兼容的 `~/.codex/auth.json`。仅有 API Key、只在浏览器里登录或只有钥匙串登录记录都不够。这是独立的社区工具，不是 OpenAI 官方产品。

## 安装

**交给 Codex 安装**：复制下面这句话发给 Codex。

```text
请帮我安装并启动这个 Mac 悬浮窗：https://github.com/daoge-ai/codex-quota-float 。先检查 README 和 install.sh，使用正式发布包并校验 SHA-256，不要读取或打印我的登录文件，不要关闭系统安全检查。
```

**自己安装**：点击上方「下载 Mac 通用版」，解压后将 `CodexQuotaFloat.app` 拖进个人主目录下的「应用程序」文件夹（`~/Applications`），双击打开，再切回 Codex 桌面应用。无需 Xcode、Homebrew 或管理员权限。

**终端安装**（已装 Git）：在没有同名目录的位置运行这一行。

```bash
git clone --depth 1 --branch v1.0.0 https://github.com/daoge-ai/codex-quota-float.git && bash codex-quota-float/install.sh
```

安装脚本下载固定版本，检查 SHA-256、应用签名完整性与标识，安装到 `~/Applications/CodexQuotaFloat.app` 并启动。不覆盖已有应用；仅安装不启动可用 `bash install.sh --no-open`。安装不会修改 Codex、自动打开动态翻译或添加启动项。

> 发布包使用本地 ad-hoc 签名，**未经 Apple 公证**。校验值用于核对文件，不等于开发者身份认证。若 macOS 提示无法验证，请先核对来源和校验值，参阅 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)，或自行从源码构建。请勿关闭系统安全保护。

## 怎么用

- **显示与隐藏**：仅当前台应用为 `Codex.app` 或 `ChatGPT.app` 时显示。不是浏览器插件，不跟着网页标签走。拖动可换位置，右键可退出。隐藏时仍定时刷新，退出后停止。
- **额度**：每 5 分钟刷新，点 ↻ 手动刷新。显示接口返回的第一个额度窗口，不一定是周额度。网络异常时可能保留上次的数值。提示登录时，请先用 ChatGPT 账号登录 Codex 后重新启动本应用。
- **动态提醒（可选）**：点击铃铛，确认开启后每 10 分钟查询 [codex-reset.com](https://codex-reset.com/) 转录的 [Tibo 公开帖子](https://x.com/thsottiaux)。红色叹号表示未读，橙色警告表示检查或翻译错误。打开面板可看原文、中文和判断依据，点外面收起。可在面板内停用。
- **翻译会消耗 Codex 额度**。需要兼容的已登录 Codex CLI（支持 `codex exec` 的隔离及结构化输出参数）。首次最多处理 15 条，之后处理尚未分析的帖子。找不到 CLI 或翻译失败时仍可查看已获取的原文。停用后不再发起检查，已提交的请求可能仍会完成。
- 开启动态后可允许 macOS 通知。首次历史同步不弹提醒；新帖可能涉及重置才会提醒。数据可能延迟、遗漏，语义判断也可能出错，**不代表你的账户已获得重置**。

### 随 Codex 自动启动（可选）

安装到 `~/Applications` 后，想让下次打开桌面客户端时自动启动悬浮窗，可运行：

```bash
bash ~/Applications/CodexQuotaFloat.app/Contents/Resources/open-with-codex.sh on
```

这会添加用户启动项 `io.github.daoge-ai.codex-quota-float.follow`，每 10 秒检查一次 `/Applications` 下的 Codex / ChatGPT 主进程。手动退出悬浮窗后，本次不会强制重开。要取消联动，将命令末尾的 `on` 改成 `off`。

## 数据与卸载

- 应用启动时会读取本机 Codex 登录文件，向 `chatgpt.com` 查询用量，必要时向 `auth.openai.com` 请求续期。凭据存入 macOS 钥匙串，不写回登录文件。相关接口或登录格式变化可能影响使用。
- 只有启用动态后才会请求第三方数据源。应用通过本机 Codex CLI **在线**分析公开帖子及相关上下文，不向动态数据源发送登录凭据。数据来源：[codex-reset.com](https://codex-reset.com/)（[接口说明](https://codex-reset.com/developers)）。
- 本地账户元信息、额度快照和动态缓存位于 `~/Library/Application Support/CodexQuotaFloat/`。反馈问题时请勿上传登录文件、钥匙串内容或未脱敏的缓存。
- 卸载：若开启了启动联动，先执行上面的 `off` 命令，再右键退出并将应用移到废纸篓。要清除本应用的数据，另行删除上述缓存目录、偏好域 `io.github.daoge-ai.codex-quota-float` 和钥匙串中服务名为 `io.github.daoge-ai.codex-quota-float.secrets` 的项目。**不要删除 Codex 自己的登录文件**。

## 从源码构建

需要包含 Swift 6 的 Xcode 或 Command Line Tools。在仓库根目录：

```bash
swift build -c release
.build/release/CodexQuotaCoreTestRunner
.build/release/CodexQuotaBarFrameTestRunner
bash scripts/build.sh
```

产物：`.build/CodexQuotaFloat.app`、`.build/CodexQuotaFloat.zip`、`.build/SHA256SUMS`。请运行打包后的应用，而不是裸可执行文件。运行应用后可用 `swift scripts/test-widget-foreground.swift` 检查窗口层级；测试会短暂切到 Finder，再切回桌面客户端。

## 来源与许可

基于 Calvin Ma 的 [Marchfool/codex-quota-bar](https://github.com/Marchfool/codex-quota-bar/tree/9c2765caf4aa4c4f0624e9c9899d6668da97797e) 改编，沿用 [MIT License](LICENSE) 并保留原作者版权声明。此版本聚焦前台悬浮窗、额度提醒与可选双语动态，不包含原版仪表盘或桌面小组件扩展。
