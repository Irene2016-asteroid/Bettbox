tsubasa 协议升级到 313.90（安全修复版）。

- 与任意 310 / 312 / 313 服务端互通，老服务端不用先升也能用本版客户端；但公网可达的服务端建议尽快升 313.90。
- 313.90 安全修复：无密码陌生人此前可让服务端占用约 500 MB 半握手内存、洪水堵住新客户端，现降至约 13 MB 并已修复；服务端在 Linux 上还会用 nftables 挡 ConfusedTCP 内核远程崩溃（CVE-2026-157840）。
- 性能：FEC 修复在无 GFNI 的 CPU 上快 29–41%，空闲连接 CPU 占用降 19–32%，小内存服务端多下载不再被杀。
- 本版仅升 Go 模块 v1.313.71 -> v1.313.90，API 无破坏、零代码适配，单测全过。
- versionCode 2026123003，与 .11 同签名可覆盖安装。

## 下载

- 安卓：Bettbox-1.20.7-tsubasa.12-android-arm64-v8a.apk（同签名覆盖升级）
- Windows 安装包：Bettbox-1.20.7-tsubasa.12-windows-amd64-setup.exe（未签名，SmartScreen 选「仍要运行」）
- Windows 便携版：Bettbox-1.20.7-tsubasa.12-windows-amd64-portable.zip
- 校验：sha256sums.txt

许可证：Bettbox/mihomo GPL-3.0，tsubasa PolyForm Noncommercial 1.0.0，仅非商业使用，详见仓库 LICENSES/ 与 NOTICE.md，许可证文件随包分发。
