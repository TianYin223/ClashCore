# ClashCore

ClashCore 是一个面向 **KernelSU / SukiSU** 的 Android Root 模块，用系统级 mihomo 常驻进程实现应用级透明代理和网站分流，并提供一个浅色 Apple 风格的 WebUI 控制台。

> 当前版本：**v4.0.0**  
> 仓库：https://github.com/TianYin223/ClashCore  
> 发布包：[ClashCore-v4.0.0.zip](https://github.com/TianYin223/ClashCore/releases/download/v4.0.0/ClashCore-v4.0.0.zip)（GitHub Releases）

## 这是什么

ClashCore 不需要一直打开 Clash App。模块会在开机后由 KernelSU/SukiSU 启动守护进程，运行 mihomo，并通过 WebUI 管理：

- 多订阅导入、更新、切换
- 节点列表、测速、节点切换
- 应用白名单 / 全局代理模式
- 应用直连例外
- 代理网站与直连网站
- TUN 模式与无 TUN 透明重定向模式
- IPv6 开关
- 配置校验、回滚、备份与恢复
- 活动连接与流量统计
- DNS、Private DNS、mihomo 内核信息
- WebUI 日志查看

## 主要特性

### 分流

- 默认白名单：勾选应用走代理，未勾选应用直连
- 可选全局代理：未勾选应用走代理，勾选应用强制直连
- 每应用独立策略：继承 / 强制代理 / 强制直连 / 国内直连
- 支持按 UID / 进程名匹配应用
- 支持域名后缀、通配符、IP/CIDR
- 规则模板：Telegram、AI 网站、流媒体、国内直连
- 批量选择当前筛选应用
- 配置导入/导出
- 脱敏日志导出
- 节点服务器地址自动直连，避免 TUN 回环
- 支持多个订阅和节点健康检查
- 订阅更新失败保留旧订阅
- WiFi SSID / 移动网络独立保存规则

### 两种代理引擎

#### TUN 模式

- mihomo TUN + fake-IP
- 兼容性更传统
- 会创建 `utun` 接口

#### 无 TUN 透明重定向模式

当前默认的隐身方向：

- 不创建 `utun`
- 关闭 `mixed-port`，不再监听 `7890`
- 关闭 TCP 控制端口 `9090`
- 控制 API 使用仅 root 可访问的 Unix Socket：
  ```text
  /data/adb/clash/run/api.sock
  ```
- DNS 使用 `redir-host`，不再返回 fake-IP 地址段
- 只对勾选应用 UID 建立 TCP/UDP 重定向规则
- DNS 查询统一交给 mihomo DNS
- 对勾选应用拒绝 IPv6 直连泄漏
- 支持一键切回 TUN 模式

实现细节说明：无 TUN 模式使用 Android `netfilter REDIRECT + mihomo redir-port` 做透明重定向，而不是内核 `TPROXY` target；这样避免了 Android local OUTPUT 不支持 TPROXY target 的问题。

### WebUI

- 仅浅色模式，不提供深色界面
- Apple 风格玻璃顶栏和底部导航
- 弹簧阻尼页签指示器，切换中途可再次点击
- 状态 Hero 卡
- 大标题排版、统一圆角、卡片层次
- iPhone 风格开关、按压反馈
- 支持 `prefers-reduced-motion`、`prefers-reduced-transparency` 和 `prefers-contrast`
- 一键网络诊断
- 自定义 DNS / DoH
- 规则命中与活动连接查看
- 流量统计

### 稳定性

- daemon 单实例锁
- 网络接口自动探测与切换监听
- 配置先执行 `mihomo -t` 再应用
- 启动失败自动恢复旧配置
- 备份和恢复当前状态、订阅、规则
- 恢复网络命令可关闭代理并清理规则
- 日志轮转
- 原生模块更新：`module.prop` 声明 `updateJson`，管理器据此提示新版本
- 配置应用锁，避免后台 daemon 和手动操作并发启动 mihomo
- `action.sh` 模块快捷开关
- 严格数据目录权限：
  ```text
  /data/adb/clash                 700
  /data/adb/clash/state           700
  /data/adb/clash/run             700
  /data/adb/clash/run/api.sock    600
  ```

## 安装

1. 确认设备已有 KernelSU / SukiSU 和 root。
2. 从 [Releases](https://github.com/TianYin223/ClashCore/releases/tag/v4.0.0) 下载并刷入 `ClashCore-v4.0.0.zip`。
3. 重启手机。
4. 打开管理器 → 模块 → ClashCore → WebUI。
5. 添加 Clash 格式订阅。
6. 在应用页勾选需要代理的应用。
7. 打开右上角总开关。

## 目录结构

```text
.
├── README.md
├── CHANGELOG.md
├── module.prop
├── customize.sh
├── service.sh
├── action.sh
├── scripts/
│   └── ctl.sh
├── webroot/
│   └── index.html
├── bin/
│   └── mihomo
```

模块发布包不放在源码树中，统一放在 GitHub Releases。

## 管理器内更新

`module.prop` 中的 `updateJson` 指向仓库根目录的 `update.json`，KernelSU / SukiSU 管理器可以读取远端 `versionCode` 并在新版本发布后显示更新提示，直接下载 GitHub Releases 中的 ZIP 更新。

## 运行数据

模块数据保存在 root 专属目录：

```text
/data/adb/clash/
├── config.yaml
├── state/
├── subs/
├── profiles/
├── backups/
├── log/
└── run/
```

这些内容不会提交到仓库，也不应上传到公开网络。

## 与 Root / Bootloader 隐藏模块的关系

ClashCore 只负责网络代理和分流，不负责隐藏 Root、LSPosed、Zygisk 或 Bootloader 状态。

本项目设计上应与这些已有模块配合使用：

- HideBL
- PlayIntegrityFix
- TrickyStore
- Zygisk Next
- HMA-OSS Zygisk
- LSPosed

ClashCore 不会主动 hook 其他应用；网络层隐藏主要由无 TUN、Unix Socket、无 fake-IP 和按 UID 规则完成。

## 已知限制

- 无 TUN 模式仍是 Android 本机透明代理，不能保证对所有安全检测 100% 不可见。
- 本地仍会监听：
  ```text
  127.0.0.1:17892  透明 TCP/UDP 重定向
  127.0.0.1:11053  mihomo DNS
  ```
  普通应用不会主动扫描，但专业安全软件仍可能发现本地端口。
- 选中应用的出口 IP 会变为代理节点 IP，这是代理本身无法隐藏的物理事实。
- 无 TUN 模式目前不支持完整的 IPv6 透明代理；勾选应用的 IPv6 会被拒绝以避免泄漏。
- 全局代理模式与无 TUN 模式的组合支持有限，切换前请先在 WebUI 确认状态。
- 内核在线更新已实现下载、gzip 解压、校验和失败回滚，但没有把所有上游版本都做过兼容性验证。
- 节点线路健康取决于订阅服务本身。

## 安全与使用提醒

- 请只从可信来源获取模块 ZIP 和 mihomo 二进制。
- 不要将 `/data/adb/clash`、订阅 URL、节点配置、API secret 或日志上传到公开仓库。
- 使用前请备份现有网络和模块配置。
- 这是系统级网络模块，错误配置可能导致暂时断网；WebUI 设置页提供“恢复网络”和“配置回滚”。
- 请遵守所在地区和网络服务的使用条款。

## 开源说明

本仓库包含：

- 模块控制脚本
- WebUI 源码
- 模块打包脚本和安装脚本
- Android arm64 mihomo 二进制
- 可直接刷入的发布 ZIP

如果只需要源码，可以不下载 `bin/mihomo` 和 ZIP，自行从 mihomo 官方项目获取对应版本二进制并替换。

## License

本项目未指定开源许可证前，默认保留所有权利。若计划再分发，请先确认 mihomo 及其依赖的许可证要求。
