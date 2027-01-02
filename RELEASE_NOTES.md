tsubasa 内核直接升至 **v314.75**（跨过上游 .15/.16/.17，与 Mac 及 5 台 VPS 完全对齐），保留克制版 macOS Liquid Glass 毛玻璃 UI，同签名覆盖升级。

### 本次更新
- **tsubasa `v313.91` → `v314.75`**：
  - 修复 `look=quic` 伪装域名失效后死磕重连导致超时（#120）
  - 网络闪断不再误判为墙阻断并狂开连接/误拉黑域名
  - 改进会话速度记忆、起速及并发下载下网页首屏延迟
  - 降 CPU 开销（加解密 -4%～7%，AVX2 修复 -15%～25%）
  - 包含 `v314.03` 安全修复与 `v314.67`/`v314.72` 全部改进
- **Android 信息**：`versionCode 2027010201`，包名 `com.nep.bettbox.tsubasa`，与 `v1.20.7-tsubasa.14-glass` 同签名可直接覆盖安装。
- **UI**：保留克制版 macOS Liquid Glass 毛玻璃底栏/卡片。

### 下载
- `Bettbox-1.20.7-tsubasa.17-android-arm64-v8a.apk`
- 校验：`sha256sums.txt`

许可证：Bettbox/mihomo GPL-3.0，tsubasa PolyForm Noncommercial 1.0.0，仅非商业使用。
