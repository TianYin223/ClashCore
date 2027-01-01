# Changelog

## v4.0.0

- 新增每应用策略：继承 / 强制代理 / 强制直连 / 国内直连
- 新增 WiFi SSID 与移动网络独立配置档案
- 新增规则模板：Telegram、AI 网站、流媒体、国内直连
- 新增应用批量选择和筛选结果全选/清空
- 新增管理器内更新元数据 updateJson / update.json
- 新增一键网络诊断
- 新增自定义 DNS / DoH 设置
- 新增配置导入/导出
- 新增脱敏日志导出
- 新增订阅失败自动保留旧订阅（更新校验）
- 新增节点测速结果本地持久化
- 新增活动连接和流量查看
- 新增 action.sh 模块快捷开关
- 新增 apply 并发锁，避免 daemon 与手动配置同时启动 mihomo
- 修复自定义 DNS 空值恢复和 Shell 校验语法问题
- 保留浅色 Apple 风格 WebUI 和无 TUN 透明重定向引擎

## v3.1.0

- 重构 WebUI 为浅色 Apple 风格
- 新增毛玻璃顶栏和底部悬浮导航
- 新增弹簧阻尼页签指示器
- 新增首页 Hero 状态卡和指标网格
- 改版按钮、开关、卡片、Toast、日志区域
- 支持 `prefers-reduced-motion`、`prefers-reduced-transparency` 和 `prefers-contrast`
- 保持无深色模式
- 保留 v3.0.0 的无 TUN 代理、TUN 回退和所有控制命令

## v3.0.0

- 新增无 TUN 透明重定向引擎
- 关闭 `mixed-port`、`7890` 和 `9090`
- 控制 API 改为 Unix Socket：`/data/adb/clash/run/api.sock`
- DNS 改为 `redir-host`，移除 fake-IP
- 按勾选应用 UID 建立 TCP/UDP 重定向规则
- 增加 IPv6 直连拒绝规则
- 收紧 `/data/adb/clash` 和 state/run 目录权限
- Unix Socket 权限设为 `600`
- 支持 WebUI 在 TUN 与无 TUN 引擎之间切换

## v2.3.0

- 增加白名单 / 全局代理模式
- 应用直连例外列表
- 按接口保存模式和规则
- mihomo 内核在线下载
- gzip 解压和二进制版本校验
- 内核启动失败自动回滚
- 增加非法 URL 和错误文件保护

## v2.2.0

- 增加全局代理状态
- 增加应用直连例外基础配置
- 按物理接口保存代理应用、直连应用、网站规则和模式
- 修复接口切换时规则继承和加载

## v2.1.0

- 按接口保存应用、网站、直连网站、IPv6 和模式配置
- 增加备份列表
- WebUI 支持恢复历史备份
- 增加活动连接查看
- 增加上下行流量统计
- 增加 Private DNS 和系统 DNS 属性读取
- 增加 mihomo 内核信息读取
- 备份内容补充 secret、mode、engine

## v2.0.0

- 重构控制脚本的稳定性和诊断能力
- 增加 daemon 单实例锁
- 增加网络出口接口变化监听
- 配置应用前执行 `mihomo -t`
- 配置失败自动恢复旧配置
- 增加 `recover` 一键恢复网络
- 增加配置备份和恢复
- 增加直连网站列表
- 增加 IPv6 开关
- 增加订阅自动更新间隔
- 增加健康检查
- WebUI 增加设置页、应用分页和状态轮询
- 修复 provider 节点引用、Android toybox 工具缺失、订阅名分隔符、测速接口等问题

## v1.0.3

- 移除 Android 上会破坏 netd fwmark 路由的 `routing-mark: 6666`
- 保留 `interface-name` 绑定当前物理默认出口
- 修复开启代理后所有应用无网络的问题
- 验证直连和代理可以同时工作

## v1.0.2

- 修复 Android 多 rmnet 接口选择错误
- 从每网络路由表而不是 TUN 路由表检测物理出口
- 移除错误的 `inet6-address`
- 修复应用/网站最后一行规则丢失
- 将节点服务器地址加入直连规则
- 调整 apply 顺序：先停止旧 TUN 再重新探测接口

## v1.0.1

- 修复 provider 节点通过静态名字引用失败
- 改为 pin provider 单节点
- 修复 provider 节点测速 API 路径
- 节点解析改为适配 Android toybox 的 sed/grep 实现
- 修复下载超时
- 修复状态过期节点显示
- 修复订阅名字符串分隔符问题
- 修复 disable/remove 后 daemon 仍启动
- 修复日志显示和旧 pin 文件清理

## v1.0.0

- 初始化 ClashCore 模块
- SukiSU / KernelSU 模块结构
- mihomo 常驻
- TUN 分流
- 多订阅
- 节点选择
- 应用和网站白名单
- 浅色 WebUI
