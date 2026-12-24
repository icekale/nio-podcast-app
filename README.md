# NIO Radio

Flutter 原生客户端（Android 优先）。网站仍是 [nio-podcast-web](https://github.com/icekale/nio-podcast-web) / https://nio.k4le.top/

按网站 UI/功能做原生客户端：首页今日推荐、全部专辑、搜索、专辑页、播放器、播放列表（队列/最近听过/稍后播放）。不是 WebView 壳。

下载（arm64）：[NIO-Radio.apk](https://github.com/icekale/nio-podcast-app/releases/latest/download/NIO-Radio.apk)
32 位机型：[NIO-Radio-armv7.apk](https://github.com/icekale/nio-podcast-app/releases/latest/download/NIO-Radio-armv7.apk)

```bash
flutter analyze
flutter test
ALLOW_DEBUG_SIGNING=true flutter build apk  # 本地未配置发布签名时的 debug 签名包，见「发布签名」
```

`applicationId`: `top.k4le.nio_radio`。APK 由 GitHub Actions 打包。

## 发布签名

- Release keystore：`~/.keystores/nio-radio-release.jks`（alias `nio-radio`，密码见同目录 `nio-radio-release.env`）。**务必备份这两个文件**——丢失后新版本将无法覆盖安装。
- GitHub Actions 从 Secrets（`ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD`）读取签名；release tag 自动取 pubspec 的 `version`（`v1.0.0` 这类）。
- **tag 构建（`refs/tags/v*`）必须配置全部 4 个签名 Secrets**：任一缺失会在构建开始前直接失败，不会发布 debug 签名包。非 tag 的 main / 手动构建在 Secrets 不完整时才回退 debug 签名。
- tag / 发布签名构建完成后，CI 会用 `apksigner verify --print-certs` 校验两个 APK 的 Signer #1 SHA-256 是否等于正式发布证书指纹 `985e82ed118ea3505c6256f1d88835ab50301fc943eee084a79fba5bcb1757ff`；如需轮换证书，可在仓库 Variables 设置 `ANDROID_RELEASE_CERT_SHA256` 覆盖期望值。非 tag 的 debug 回退构建不做该指纹校验。
- 本地出签名包：`source ~/.keystores/nio-radio-release.env && ANDROID_KEYSTORE_PATH=~/.keystores/nio-radio-release.jks ANDROID_KEYSTORE_PASSWORD=$ANDROID_KEYSTORE_PASSWORD ANDROID_KEY_ALIAS=$ANDROID_KEY_ALIAS ANDROID_KEY_PASSWORD=$ANDROID_KEYSTORE_PASSWORD flutter build apk`。
- 本地未配置签名时，release 构建会直接报错而不是静默回退；确需 debug 签名包时显式设置 `ALLOW_DEBUG_SIGNING=true flutter build apk`（或 `-PallowDebugSigning=true`）。
