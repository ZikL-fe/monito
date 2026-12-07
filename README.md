# ServerMonito (iOS 服务器监控客户端)

基于 SwiftUI（iOS 17.0+）实现的服务器监控与远程运维客户端，提供多面板聚合监控、实时与历史图表分析及远程运维能力，并通过 **GitHub Actions** 自动打包输出 **未签名 `.ipa`**。

## 主要功能

- **多面板聚合监控（9 大数据源 + 内置演示）**：
  - **Komari Monitor**（深度对齐：`POST /api/login` + 2FA、Bearer API Key、`POST /api/rpc2`、共享 WebSocket `/api/clients`、Ping 网络质量延迟图表、WebSocket 交互终端与 5 分钟挂起重连、RPC2 文件管理与流式上传下载、`admin:exec` 驱动 Docker/进程/vnStat、账单套餐编辑保存）
  - **SSH / SFTP 独立主机**（`Citadel` + `SwiftTerm`，支持密码 / Ed25519 & RSA 私钥导入、主机指纹变更确认、Linux & Windows 节点、到期日提醒与自动续费周期、月流量配额）
  - **Nezha V0 / V1**、**NodeGet**、**DStatus**、**Beszel**、**搬瓦工（KiwiVM）**、**CF-Server-Monitor**、**极简探针（Jijian-Monitor）**
- **节点总览与 4 种卡片样式**：完整展示、折叠紧凑、Komari 毛玻璃风格（含延迟）、分段式套餐卡；支持圆形/方形国旗、分组筛选、汇总流量显示。
- **节点详情 4-Tab 悬浮胶囊**：
  - **概览**：硬件与系统摘要、2×2 实时图表（CPU / 磁盘环 / 内存与虚拟内存 / 连接与进程）、上传下载速率图表、网络质量 Ping、vnStat 流量统计（含一键安装）、进程管理、Docker 全套管理。
  - **文件**：列表/图标网格视图、语义文件夹图标、内置代码编辑器、图片预览、相册/文件上传与同名冲突处理、流式下载。
  - **终端**：VT100/Xterm 仿真终端、挂起悬浮球、多会话切换、扩展键盘工具栏、终端脚本库（单机/批量）、Live Activity 灵动岛状态。
  - **配置**：公开备注（自定义字段 / 原始文本）、账单信息、套餐配置与同步保存。
- **同步、通知与小组件**：WebDAV 多目标同步、iCloud 同步（若签名容器支持）、本地通知收件箱、WidgetKit 服务器状态与 Komari 网络线路桌面小组件。

## GitHub Actions 自动打包未签名 IPA

1. 在 GitHub 创建一个新仓库，并将本目录推送到 `main`（或 `master`）分支：
   ```bash
   git init
   git add .
   git commit -m "Initial ServerMonito iOS app"
   git branch -M main
   git remote add origin https://github.com/<你的用户名>/<你的仓库名>.git
   git push -u origin main
   ```
2. 推送后 GitHub Actions 会自动触发 `.github/workflows/build-ipa.yml`：
   - 安装 `xcodegen` 并生成 `ServerMonito.xcodeproj`
   - 在 iOS Simulator 运行 `ServerMonitoTests` 单元测试
   - 编译 Release Archive 并打包为未签名 **`ServerMonito-unsigned.ipa`**
3. 打开仓库 **Actions** 页面 → 进入最新一次运行 → 在 **Artifacts** 中下载 `ServerMonito-unsigned-ipa` 解压得到 `ServerMonito-unsigned.ipa`。
4. 使用 **AltStore / SideStore / Sideloadly / TrollStore** 安装到 iPhone 即可使用。
