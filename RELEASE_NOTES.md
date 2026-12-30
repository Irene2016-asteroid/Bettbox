新增 macOS 版（arm64 / amd64 dmg），tsubasa 内核保持 313.90。

- macOS 包未签名、未公证：首次打开会被 Gatekeeper 拦，右键点 App 选「打开」，或在终端执行 `xattr -cr /Applications/Bettbox.app` 去掉隔离属性后再打开。
- macOS 首次启用 TUN 可能需要输入管理员密码授权特权 helper；App 内更新也可能多问一次密码。
- 本版仅 CI 增加 macOS 构建，协议与功能与 .12 一致；versionCode 2026123004，安卓与 .12 同签名可覆盖安装。

## 下载

- 安卓：Bettbox-1.20.7-tsubasa.13-android-arm64-v8a.apk（同签名覆盖升级）
- Windows 安装包：Bettbox-1.20.7-tsubasa.13-windows-amd64-setup.exe（未签名，SmartScreen 选「仍要运行」）
- Windows 便携版：Bettbox-1.20.7-tsubasa.13-windows-amd64-portable.zip
- macOS (Apple Silicon)：Bettbox-1.20.7-tsubasa.13-macos-arm64.dmg（未签名，见上）
- macOS (Intel)：Bettbox-1.20.7-tsubasa.13-macos-amd64.dmg（未签名，见上）
- 校验：sha256sums.txt

许可证：Bettbox/mihomo GPL-3.0，tsubasa PolyForm Noncommercial 1.0.0，仅非商业使用，详见仓库 LICENSES/ 与 NOTICE.md，许可证文件随包分发。
