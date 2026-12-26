# macOS 云端发布与应用内更新

macOS 源码位于本仓库的 Sources、Tests 和 script。历史 iOS/macOS 文档保留在仓库根目录。

## 发布

1. 修改 release.env 中的 APP_VERSION 和 BUILD_VERSION。版本使用三段数字，构建号为递增整数，每次发布必须高于上一版。
2. 提交并推送 main。GitHub Actions 自动执行 Swift 测试。
3. 在对应提交创建并推送标签，例如 mac-v3.0.14。工作流检查标签与版本一致，执行测试，在 macOS runner 构建 arm64 和 x86_64 通用应用，生成 DMG 和 ZIP。
4. 工作流使用仓库 Actions Secret MAC_UPDATE_SIGNING_KEY 签署清单，解压验证签名、架构和热力图资源后创建 GitHub Release。
5. 发布成功后，工作流更新 mac-channel 预发布中的签名清单。应用通过该公开地址查询更新，无需 GitHub API 凭据。

标签示例

    git tag mac-v3.0.14
    git push origin mac-v3.0.14

不需要在本机执行打包。普通 main 推送不会发布版本。工作流也可手动运行测试。发布标签不应重用。

## 应用内更新

从首次带更新功能的版本开始，应用启动后至多每六小时检查一次，也可从应用菜单的「检查更新…」或设置中手动检查。发现更新时可选择下载并重启。应用验证 Ed25519 签名、ZIP 大小和 SHA-256，辅助程序再次验证并检查应用标识、版本和代码签名。替换时保留上一份应用供恢复。更新需要目标应用的父目录可写。

首次使用需要手动安装带更新功能的版本。更新会重启应用，运行中的代码不会原地替换。流水和配置继续存放在原有位置。应用更新签名密钥保存在 GitHub Actions Secret 和本机钥匙串的 com.longwishine.langlicai.update-signing 项中，公钥固定在 Sources/UpdateCore。丢失密钥时需要通过一次手动安装迁移到新公钥。请在安全位置保管密钥备份。

## 签名与凭据

目前应用使用临时代码签名，未使用 Apple Developer ID 公证。首次从网络下载的应用可能受到 Gatekeeper 提示。正式面向广泛用户分发时应配置 Developer ID 和 Apple 公证。

AI 服务密钥从 macOS 钥匙串读取，可在设置中维护。源码和云端安装包不包含服务密钥。其他机器需自行配置密钥。测试使用模拟密钥，不访问真实钥匙串。
