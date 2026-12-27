# Bettbox Tsubasa 使用说明

在 Bettbox（mihomo 客户端）内核中原生支持 tsubasa 协议出站，手机上不用再切单节点应用，
节点可进代理组、吃订阅规则与故障转移。**仅供个人非商业试用，禁止商用售卖**，许可证见 [../NOTICE.md](../NOTICE.md)。

## 前提：自己的 tsubasa 服务端

你需要一台自己部署的 tsubasa 服务端（`tsubasa-tun`，官方仓库 AFK-in-RL/tsubasa），
服务端须以 streams 模式启动，例如：

```
tsubasa-tun -mode server -tun-addr 10.9.0.1/24 -gateway -fec -streams -multi
```

密码经环境变量 `TSUBASA_PASSWORD` 注入；`-multi` 为多端口多路径（paths）。
部署细节、systemd 单元与配置样例见上游仓库 `deploy/` 目录。本 fork 不提供任何公共节点。

## 客户端配置

1. 复制 [tsubasa-config-template.yaml](tsubasa-config-template.yaml)，把 `server` 改成你的服务端 IP/域名，
   `password` 改成你的服务端密码。
   - 若你手里是 `tsubasa://` 链接：链接里没有单独的 password 字段，
     **密码就是 `tsubasa://` 后面、`@` 前面那一整串**（末尾字符别漏），填错或漏填延迟测试直接 timeout。
2. 在 App 内「配置/订阅 → 从文件导入」导入该 YAML 并启用。
3. 先测节点延迟（应有数值而非 timeout），再开 TUN 查出口 IP 应为服务端 IP。

节点字段（与 bejiba 的 Windows 版 YAML 对齐）：

| 字段 | 说明 |
|---|---|
| `type` | `tsubasa`（兼容别名 `tsubasa-tun`） |
| `server` / `port` | 服务端地址 / 起始 UDP 端口 |
| `password` | 服务端密码 |
| `udp` | 是否启用 UDP 转发，默认 true |
| `transport` | 仅支持 `udp`（faketcp 不走 Android protect 会回环，配置期直接报错拒绝） |
| `obfs` | `tls` / `none` / 布尔值，与服务端一致 |
| `fec` / `harq` | 前向纠错开关，与服务端一致 |
| `streams` | 必须为 true |
| `paths` | 多路径数，默认 4，与服务端端口数对应 |
| `log` | true 时 relay 日志进 mihomo debug 日志，默认关 |

## 已知限制

- tsubasa 节点**不能在 App 节点编辑 UI 里编辑**，只能改配置文件导入（UI 不认识该类型）。
- `transport` 仅 UDP；Android 防回环靠 VpnService.protect 透传到每条 path 的 UDP socket。
- 本 Release 只提供 Android arm64 APK（自签名，包名 `com.nep.bettbox.tsubasa`，与官方版共存）。
- App 内更新检查已指向本 fork，不会再被官方包覆盖。
- 代理组健康检查刚启动时首拨偶发超时是 mihomo 组初始竞态，健康检查判死坏节点后自动收敛。
