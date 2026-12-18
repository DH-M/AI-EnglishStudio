# Windows 转交：iPhone 12 的 P0 测试包

已选方案：Windows 上用 Sideloadly 把本项目未签名的 IPA 本地签名，**只装到 iPhone 12 / iOS 27.2**。iPhone 17 暂不安装。GitHub Actions 只编译、封装和计算校验和；不会登录 Apple，不接收手机 UDID、账号、密码、验证码、证书或 provisioning profile。不使用越狱，不使用修改 IPA 功能或安装不明签名证书。

1. 拿到本次构建的 `AI-English-Studio-P0-unsigned.ipa`。不要用 Xcode Simulator App 或 CI 日志 ZIP 当安装包。愿意复核时可用 PowerShell 的 `Get-FileHash -Algorithm SHA256` 对照同目录的 `.sha256`。
2. 用 USB 连接 iPhone 12，解锁并在手机上同意「信任这台电脑」（若第一次连接）。用你现有的 Sideloadly，只选这台测试机，加载原始 IPA，保持默认安装签名，不注入插件，也不要改 Bundle ID。请关闭不需要的自动刷新。Windows 设备识别有问题时，先按 [Sideloadly 官方说明](https://sideloadly.io/)核对 Apple 设备组件，不重新安装已有正常运行的组件。
3. 用本次个人测试用 Apple 账号签名。若需要密码或验证码，由你在本机亲自输入；不要发到聊天、命令行、CI 或截图。Sideloadly 是第三方工具；偏向本地处理，若界面要求启用 Remote Anisette 才能继续，先停下来查看 [它的隐私说明](https://sideloadly.io/privacy)，不要默认同意。
4. 若 iOS 明确要求，在「设置 → 隐私与安全性 → 开发者模式」按系统提示开启并重启；若提示信任开发者，仅核对并信任本次你用于自签的身份。参考 [Apple 的开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)。免费开发签名通常 7 天到期，短期测试后兼顾是否保留开发者模式；重新签名时用同一 Apple 账号与首次安装实际使用的 Bundle ID 原位覆盖，不先卸载旧 App。
5. 打开 App →「真机音频验证」。先录一条不含私密信息的短句、保存并回放；关闭 App 再开、回放同一条；最后开启飞行模式检查仅设备端英文识别。用 [真机矩阵](P0-04-DEVICE-MATRIX.md) 记结果。语音识别不可用也应该能正常回放；不要把录音发到聊天或提交到仓库。

该包只用于 P0 技术验证，不是 V1.0 发布包；下载或成功签名不等于已通过真机验收。若安装失败，记录错误文字（隐藏账号标识），再定位是设备连接、签名、开发者信任还是 App 启动问题。
