tsubasa 协议升级到 313.71。

- 与任意 310 / 312 / 313 服务端互通，老服务端不用先升也能用本版客户端。
- 313.71 降低连接等待丢包时的内存占用，服务端与客户端都受益；本版仅升 Go 模块 v1.313.70 -> v1.313.71，API 无破坏、零代码适配。
- 提醒：313.43 及更早的 tsubasa 服务端存在可被持有密码者停掉的漏洞（313.70 已修），服务端还没升的建议尽快升到 313.71。
- 本版起改走 GitHub Actions 构建发版（Android arm64 + Windows amd64），sha256sums.txt 含全部资产。
- versionCode 2026123002，与 .10 同签名可覆盖安装。

## 下载

- 安卓：Bettbox-1.20.7-tsubasa.11-android-arm64-v8a.apk（同签名覆盖升级）
- Windows 安装包：Bettbox-1.20.7-tsubasa.11-windows-amd64-setup.exe（未签名，SmartScreen 选「仍要运行」）
- Windows 便携版：Bettbox-1.20.7-tsubasa.11-windows-amd64-portable.zip
- 校验：sha256sums.txt

许可证：Bettbox/mihomo GPL-3.0，tsubasa PolyForm Noncommercial 1.0.0，仅非商业使用，详见仓库 LICENSES/ 与 NOTICE.md。
