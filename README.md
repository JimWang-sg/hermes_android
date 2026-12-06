# Hermes Mobile 中文版

> **本项目是 [karem505/hermes-mobile-remote-gateway](https://github.com/karem505/hermes-mobile-remote-gateway) 的中文版分支**：应用界面、文案、发布说明与本文档全部中文化，并新增中文用户常用的功能（应用内 GitHub 更新、会话改名/归档/删除、聊天内 APK 链接一键下载安装等）。上游英文原版请访问上述仓库；本仓库的 Releases 提供中文版 ARM64 APK。

[下载最新版 APK](https://github.com/JimWang-sg/hermes_android/releases/latest) · [Tailscale 组网说明](docs/TAILSCALE.md) · [构建说明](docs/BUILDING.md) · [反馈问题](https://github.com/JimWang-sg/hermes_android/issues)

![Android](https://img.shields.io/badge/Android-ARM64-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.50.1-02569B?logo=flutter)
[![许可证：MIT](https://img.shields.io/badge/许可证-MIT-coral.svg)](LICENSE)

<a href="https://github.com/sponsors/karem505"><img src="https://img.shields.io/badge/赞助上游项目-ea4aaa?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="赞助上游项目" height="40"></a>

> **社区项目，非官方应用。** 上游 AI 项目由 [Nous Research](https://github.com/NousResearch)、[Teknium](https://github.com/teknium1) 及[上游贡献者](https://github.com/NousResearch/hermes-agent/graphs/contributors)创建。本仓库只提供安卓客户端，不含 AI 服务端本体。喜欢本项目的话，也请支持上游项目。

## 截图

以下为 1.4.0 版在安卓真机上的实拍（非效果图），已隐去私有会话标题、网关地址与状态栏；未打码的原图不公开。中文版界面从 1.5.x 起全面中文化，布局仍兼容从右到左的语言；消息正文保持自身方向，阿拉伯语等仍按原方向排版。

<p>
  <img src="docs/screenshots/bots.png" alt="机器人视图：头像、工作/空闲状态、标题与最近消息（已打码）" width="245">
  <img src="docs/screenshots/chat.png" alt="聊天界面：玻璃质感悬浮顶栏与输入框、真实演示回复" width="245">
  <img src="docs/screenshots/models.png" alt="模型选择面板：思考级别与已选模型" width="245">
  <img src="docs/screenshots/sessions.png" alt="会话管理：会话标题已打码" width="245">
</p>

## 功能

- **玻璃质感设计**：顶栏与输入框悬浮在聊天记录之上，按钮带弹性反馈、弹窗带动画，适配安卓 120Hz 滚动。
- **与自己的 AI 对话**：流式输出、思考过程与工具调用展示。
- **机器人视图**："Bots" 页签列出各配置档案的头像、标题与最近消息，点按即可进入其专属会话。
- **会话管理**：在服务器上创建、搜索、重新打开、关闭会话；抽屉中长按可改名、归档、删除；运行中的会话直接标注在"最近"列表里。
- **跨设备拉取会话**：会话已在其他设备打开时，应用会提供"拉取到手机"并保留你未发送的草稿；配套桌面插件支持反向拉取。
- **模型选择**：可搜索的模型列表、思考级别、遇到上下文敏感或高价模型切换时的明确确认。
- **过程可控**：停止、引导正在进行的回合，或排队追加后续指令；附件归属于触发它的那一条消息。
- **文件处理**：附加文件/图片、预览收到的图片、下载或打开生成的文件。
- **语音输入**：录音后通过服务端配置的转写后端转成文字。
- **后台可见**：安卓前台连接服务 + 本地完成通知（进程存活期间）。
- **后台活动面板**：输入框上方实时列出当前会话的后台终端任务与子代理，可查看输出、停止任务或清理已完成项。
- **多网关**：可保存多个网关（私有 Tailscale 主机或公网 HTTPS 部署），一键切换，凭据保存在系统安全存储中。
- **安全登录**：凭据使用 Flutter Secure Storage 保存，可选生物识别解锁。
- **应用内更新**："关于"页查看当前版本、从 GitHub 检查新版本、下载并安装；聊天中的 APK 链接也可直接下载安装。

## 下载与安装

1. 打开上方的"下载最新版 APK"或进入 [Releases](https://github.com/JimWang-sg/hermes_android/releases)。
2. 下载最新版本的 `hermes_mobile_drawer_sessions_v*.apk`（ARM64 安卓设备）。
3. 如系统提示，允许通过你使用的浏览器/文件管理器安装 unknown sources，并确认安装。
4. 安装 [Tailscale 安卓客户端](https://tailscale.com/download/android)，并接入与你的服务端相同的 tailnet（公网 HTTPS 部署无需 Tailscale）。
5. 参考 [Tailscale 配置说明](docs/TAILSCALE.md)，在应用内填写服务端地址与账号密码。

安装前若已有旧版，直接覆盖安装即可（版本号递增）；若签名冲突，先卸载旧版。开发签名版本仅用于测试，不能覆盖正式签名版。

## 工作原理

```text
安卓手机                         你的电脑 / 服务器
Hermes Mobile  ── Tailscale ──>   hermes serve
  Flutter 界面                     带鉴权的 HTTP + WebSocket 网关
  前台服务                         AI 服务端 + 你的模型、工具与文件
```

应用使用密码登录、会话 Cookie、一次性 WebSocket 票据，并通过 `/api/ws` 走 JSON-RPC。AI 代理运行在你的服务端，不在手机上运行。模型密钥属于服务端配置，不要把服务商 API Key 填进应用的密码框。

**Tailscale 只负责私有网络，应用鉴权仍然有效。** 直连时使用主机的 tailnet 地址和端口即可；Tailscale Serve 可追加仅 tailnet 可用的 HTTPS。Tailscale Funnel 是另一个功能（会把服务公开暴露），本项目不需要它。

更多细节见 [Tailscale 配置说明](docs/TAILSCALE.md)（该文档暂为上游英文版）。应用也支持保存多个网关并在"网关与连接"页一键切换，每个网关的凭据独立保存；公网 HTTPS 网关无需手机安装 Tailscale。

## 服务端插件（跨设备拉取）

拉取其他设备上正在运行的会话，需要服务端提供 `session.takeover` 方法。插件位于 [`server-plugin/mobile-session-takeover`](server-plugin/mobile-session-takeover/README.md)，独立于上游目录，不会被 `hermes update` 覆盖：

```sh
cp -r server-plugin/mobile-session-takeover ~/.hermes/plugins/
hermes plugins enable mobile-session-takeover
systemctl --user restart hermes-serve.service   # 重启所有可能持有会话的服务端
```

没有该插件时应用照常工作，仅"拉取到手机"会被拒绝（`unknown method: session.takeover`）。

## 桌面插件（反向拉取）

跨设备拉取配有一个单文件桌面插件，安装方式：

```sh
mkdir -p ~/.hermes/desktop-plugins/pull-session
cp desktop-plugin/pull-session/plugin.js ~/.hermes/desktop-plugins/pull-session/plugin.js
```

重启桌面应用后，命令面板（`Cmd+K`）会出现"拉取会话到本机"；当其他设备拉走会话时窗口会有通知。该插件同样依赖服务端的 `session.takeover`。

## 环境与兼容性

- 安卓 **7.0+（API 24+）**，ARM64。最低版本从发布包清单核对；真机测试在安卓 16 上完成，未逐一验证所有系统版本。
- 可访问的 AI 服务端，启用 `hermes serve`、密码鉴权、`/api/auth/ws-ticket` 与 `/api/ws`。
- 跨设备拉取需要服务端安装 `mobile-session-takeover` 插件（见上）。没有时应用仍可使用，仅拉取功能被拒绝。
- 服务端需已配置模型/服务商。
- 已验证的开发环境：Flutter **3.50.1**、Dart **3.14**、JDK **21**；构建产物经 `aapt dump badging` 核对版本号。
- 上游版本兼容性不做保证，请查阅 `hermes serve --help` 与[官方文档](https://hermes-agent.nousresearch.com/docs/)。

## 当前限制

- 这是社区版本。后台通知是**安卓本地通知**，不是云端推送；强制停止、重启、厂商省电限制或 VPN 断开都会影响送达。
- 真机短时测试观察到了同一进程、前台服务与完成通知，不能证明长时间深度休眠下的可靠性。
- 跨设备拉取仅适用于**同一服务端 home/profile** 的不同进程；每个可能持有会话的服务端都要装插件配合释放，否则只能等会话空闲才释放。
- 文件由你的服务端及其模型/工具处理，请自行评估服务商的数据政策；并非所有模型都能理解图片。
- 应用允许私有 tailnet 使用 HTTP。不要在不可信的明文 HTTP 局域网或公网端点发送凭据，尽可能使用仅 tailnet 可见的 HTTPS。

## 开发

```sh
git clone https://github.com/JimWang-sg/hermes_android.git
cd hermes_android
flutter pub get
flutter analyze --no-pub
flutter test
flutter build apk --release --target-platform android-arm64
```

升版本统一用 `tools/bump_version.sh X.Y.Z+N`（同步 `pubspec.yaml` 与 `lib/version.dart`），构建后用 `aapt dump badging` 核对产物版本。发布脚本流程见本仓库 Releases；稳定版下载以 Releases 为准。

[构建与签名说明](docs/BUILDING.md) · [贡献指南](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [更新日志](CHANGELOG.md)

## 致谢与许可

- **上游 AI 项目**：[Nous Research](https://github.com/NousResearch)、[Teknium](https://github.com/teknium1) 及[全体贡献者](https://github.com/NousResearch/hermes-agent/graphs/contributors)；原始仓库：[NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent)。
- **安卓客户端**：由 [Karem](https://github.com/karem505) 维护上游版本，本仓库为其中文版分支。
- 基于 Flutter/Dart、Tabler Icons 及 `pubspec.yaml` 中的开源库构建，各自的许可随其原始项目。
- 项目名及相关素材用于标识上游项目，不表示任何关联、赞助或背书；本仓库代码许可不授予商标权。

客户端代码：[MIT](LICENSE)。上游 AI 项目的 MIT 声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
