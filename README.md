# ClashCore

ClashCore 是一个面向 **KernelSU / SukiSU** 的 Android Root 模块，用系统级 mihomo 常驻进程实现应用级透明代理和网站分流，并提供一个浅色 Apple 风格的 WebUI 控制台。

> 当前版本：**v3.1.0**  
> 仓库：https://github.com/TianYin223/ClashCore  
> 发布包：[ClashCore-v3.1.0.zip](https://github.com/TianYin223/ClashCore/releases/download/v3.1.0/ClashCore-v3.1.0.zip)（GitHub Releases）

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
- 支持按 UID / 进程名匹配应用
- 支持域名后缀、通配符、IP/CIDR
- 节点服务器地址自动直连，避免 TUN 回环
- 支持多个订阅和节点健康检查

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

### 稳定性

- daemon 单实例锁
- 网络接口自动探测与切换监听
- 配置先执行 `mihomo -t` 再应用
- 启动失败自动恢复旧配置
- 备份和恢复当前状态、订阅、规则
- 恢复网络命令可关闭代理并清理规则
- 日志轮转
- 严格数据目录权限：
  ```text
  /data/adb/clash                 700
  /data/adb/clash/state           700
  /data/adb/clash/run             700
  /data/adb/clash/run/api.sock    600
  ```

## 更新原因与版本历史

### v3.1.0

**原因**：旧 WebUI 视觉层次较弱，导航和状态反馈不够清晰。

**更新**：

- Apple 风格浅色 WebUI 重构
- 毛玻璃顶栏和底部导航
- 弹簧页签指示器
- Hero 状态卡和指标网格
- 新的排版、圆角、颜色和动效
- 无深色主题，保持纯浅色
- 可访问性支持

### v3.0.0

**原因**：TUN 模式会暴露 `utun`，fake-IP 和本地端口也容易成为代理指纹；用户需要在 Root 环境下尽量降低网络层可见性。

**更新**：

- 无 TUN 透明重定向引擎
- `enhanced-mode: redir-host`
- 关闭 `mixed-port`
- 控制 API 改 Unix Socket
- 仅按 UID 接管勾选应用
- DNS 统一重定向
- 数据目录和 socket 严格权限
- 保留 TUN 模式作为回退

### v2.3.0

**原因**：后续需要在界面上管理全局代理、应用直连例外和内核版本。

**更新**：

- 白名单 / 全局代理模式
- 应用直连例外
- mihomo 内核在线下载、gzip 解压、`-v` 校验和失败回滚
- 内核版本读取

### v2.2.0

**原因**：不同网络环境需要不同规则，避免每次切换 WiFi/移动数据后重新配置。

**更新**：

- 白名单 / 全局模式状态保存
- 应用直连列表
- 按出口接口保存规则档案

### v2.1.0

**原因**：需要更方便地检查使用状态、恢复配置和排查连接问题。

**更新**：

- 按物理接口保存应用、网站、IPv6 和模式配置
- 备份列表与 WebUI 恢复
- 活动连接和上下行流量查看
- Private DNS / 系统 DNS 属性 / mihomo 内核信息
- 备份包含 secret、模式、引擎等状态

### v2.0.0

**原因**：v1.x 的 TUN 路由在 Android 上出现过断网和规则生成问题，需要整体稳定性升级。

**更新**：

- daemon 单实例锁
- 网络接口变化监听
- 配置校验和失败回滚
- 一键恢复网络
- 直连网站
- IPv6 开关
- 自动更新订阅间隔
- 健康检查和诊断
- WebUI 设置页、分页应用列表和丝滑动画

### v1.0.3

**原因**：v1.0.2 中 `routing-mark: 6666` 在 Android 上破坏 netd fwmark 路由选择，导致开启代理后所有应用无网络。

**更新**：

- 移除 Android 上的 `routing-mark`
- 保留 `interface-name` 绑定当前物理出口
- 实测直连和代理恢复正常

### v1.0.2

**原因**：Android 多网卡、IPv6 和规则最后一行丢失会导致浏览器打不开、网络抖动，Telegram 勾选无效。

**更新**：

- 从 Android 每网络路由表检测真实默认接口
- 修复 `interface-name` 选择错误
- 移除错误的 `inet6-address`
- 修复应用/网站最后一行不生成规则
- 节点服务器地址加入 DIRECT 规则
- 调整 apply 顺序，先停旧 TUN 再探测接口

### v1.0.1

**原因**：初版在真实设备上暴露出 provider 节点引用、Android toybox 工具缺失和 WebUI 测速接口错误。

**更新**：

- PROXY 组改为 pin provider 单节点
- 修复 provider 节点测速路径
- 节点解析改用 sed/grep 适配无 awk/wget/ip 的 Android toybox
- 修复订阅名分隔符和状态过期
- 修复 disable/remove 后 daemon 仍拉起
- 修复下载超时和日志显示

### v1.0.0

初始版本：

- KernelSU/SukiSU 模块骨架
- mihomo 常驻
- TUN 分流
- 多订阅
- 节点选择
- 应用/网站白名单
- 浅色 WebUI

## 安装

1. 确认设备已有 KernelSU / SukiSU 和 root。
2. 从 [Releases](https://github.com/TianYin223/ClashCore/releases/tag/v3.1.0) 下载并刷入 `ClashCore-v3.1.0.zip`。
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
├── scripts/
│   └── ctl.sh
├── webroot/
│   └── index.html
├── bin/
│   └── mihomo
```

模块发布包不放在源码树中，统一放在 GitHub Releases。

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
