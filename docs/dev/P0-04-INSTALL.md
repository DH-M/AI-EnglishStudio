# iPhone 12 真机验收前：官方安装路径

测试机 iPhone 12 / iOS 27.2，iPhone 17 暂不安装。当前没有付费 Apple Developer Program，也不需要为了个人真机试跑先购买。建议使用 **Xcode 27.2** 和能连接 iPhone 的 Mac；Apple 标注 Xcode 27.2 需要 **macOS Tahoe 26.6 或更新版本**。参考 [Xcode 系统要求](https://developer.apple.com/cn/xcode/system-requirements/) 和 [使用实体设备运行应用](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)。

1. 在 Mac 的 Xcode 登录自己的 Apple Account。需输入账户密码/验证码时只在官方界面，由本人操作，不在聊天、仓库或 GitHub Actions 中保存。
2. 取得此私有仓库的 `spike/p0-ios` 分支，打开 `ios/EnglishStudioSpike.xcodeproj`。在 App target 的 Signing & Capabilities 中选择自己的 Personal Team 和自动签名；不把个人 Team ID 或签名改动提交。如果默认测试 Bundle ID 不可用，另设本机专用 Bundle ID。
3. USB 连接并信任测试 iPhone，按 Xcode 提示在 iOS 设置中打开开发者模式（若需要）；选择 **实体 iPhone 12** 为运行目标，然后 Run。先不要为 iPhone 17 安装。
4. App 入口选「真机音频验证」。首击请求麦克风权限，授权后再次点击才开始；录一条无隐私的短句，停止、回放、关闭重开再回放。对录音、拒绝权限和飞行模式按 [检查表](P0-04-DEVICE-MATRIX.md) 逐项记录，不提交录音、转写或设备标识。

免费 Personal Team 不等于长期分发，Apple 说明其签名/设备注册有短期限制，过期需 Xcode 重新部署。尚无 Mac 时，当前 Actions 的无签名构建**不能直接安装**，也不自动转用 TestFlight 或购买会员。参考 [Apple 开发者账号说明](https://developer.apple.com/help/account/basics/about-your-developer-account)。
