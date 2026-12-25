# AI-02 配置验证宿主（独立、本地）

本目录只为验证 DeepSeek 配置页。它不是正式 App、P4.2 候选或第二条产品线，也不会出现在正式项目的 Sources 中。App 唯一入口是 `AI08ConfigPrototypeRoot()` → 设置 → AI 助手。宿主不导入课程、学习库、录音、卡片、会话历史或其他模块。不会自动读取 Key/发请求。默认总开关关闭，使用真 Key 或发送真实消息只能由用户在获准的设备上操作。

## 双版本固定及离线暂存

- **AI-02 实现**固定为 `4f0bc9b374c6f673f01d1a256664df7667f352ca`。此提交的原型包只有 8 个实现文件、1 个测试文件、manifest 和 Windows 检查脚本。宿主准备工具直接读取该提交的 git blob；用于编译的 10 个包文件逐字节暂存，不读当前 Sources，不纳入以后新增的 AI-03～05 文件。不从网络补取任何依赖。
- **宿主提交**另行登记完整 SHA。`--host-sha` 仅接受本地现有的完整提交对象，并要求该提交继承 AI-02 固定点；宿主的 project.yml、App shim、UI 测试亦从该对象提取。两个 SHA 与所有输入文件摘要写入临时目录 `source-receipt.json`。这里没有凭据、问答或模拟课程附件。该文件只证明源码来源，不证明编译或真实连接。
- 只做结构检查：在仓库根运行 `python3 -B prototypes/ai-assistant/ConfigProbeHost/prepare_host.py --check`。可选 `--stage-preview` 会把冻结包与工作树宿主放进**全新的**系统临时目录；现有目录不会覆盖或清理。此模式仅用于结构检查，不能作为冻结的构建凭证。Windows 已实际检查并暂存 10 个包文件、3 个宿主输入，逐字节核对通过；未生成 Xcode 工程、未执行 Swift 编译。
- XcodeGen 配置使用 JSON 语法（合法 YAML），`FrozenAI02` 只引用同一临时目录中 `../FrozenAI02`。不应该直接在本目录生成项目。工程没有远端包、第三方 SDK、构建脚本、ATS 例外、麦克风/相册/语音识别权限或额外 entitlement。

## 宿主审查整改与实测

在预览模式中，先检查全部 3 个白名单输入，再读取任何内容。路径每一级须是普通目录、末级须为普通文件；符号链接、Windows 重解析点（含 junction）、越界和文件身份变更均拒绝。先校验系统临时根不在此仓库注册的任何工作树中，才创建新目录。实际冻结模式另需宿主 HEAD、暂存区、工作树和执行脚本的原始字节与指定 SHA 匹配。若工作树使用换行转换，另建精确字节的独立清洁测试 checkout，勿改开发者现有工作树或全局配置。

整改后在 Windows 实跑 `prepare_host.py --check`、`test_prepare_host.py`（**6/6**）及新的 `--stage-preview` 通过。负例覆盖三目标 Bundle ID、目标/配置条件签名覆写、合成链接/重解析点与非普通文件、整组验证前禁止读取、越界和拒绝在任一已注册工作树中创建临时目录。测试使用合成元数据和内存修改，不创建真实外部链接。上述不代表 XcodeGen 原生生成或 XCTest 已通过。

## 独立原生验证方法（尚未运行）

以下是**后续有原生验证授权时**的 Mac 本机命令，不是现在运行 CI 的授权。先核实主机具备已批准的 Xcode 16.4 (16F6)、iOS 18.5 合成模拟器、XcodeGen 2.44.1 和 Python 3.9+。不自动安装工具或生成真实账户数据。iOS 部署目标仍为 17.0。选一个无用户数据的独立模拟器，不重置当前设备或真实 App。

```sh
# 在持有冻结对象的本地 AI 工作树，设置已批准的完整 HOST_SHA 和隔离的 SIM_UDID。
: "${HOST_SHA:?需先确认独立宿主提交}" "${SIM_UDID:?请选择已有的隔离 iOS 模拟器}"
test "$(git rev-parse HEAD)" = "$HOST_SHA" || exit 1
H=prototypes/ai-assistant/ConfigProbeHost
git diff --quiet "$HOST_SHA" -- "$H" || exit 1
git diff --cached --quiet "$HOST_SHA" -- "$H" || exit 1
test -z "$(git ls-files --others --exclude-standard -- "$H")" || exit 1
git cat-file blob "$HOST_SHA:$H/prepare_host.py" | cmp - "$H/prepare_host.py" || exit 1
xcodebuild -version
xcodegen --version
# 人工核对上述工具版本和 git 状态后继续；不要使用 P4.2 的构建模式或权限。
OUT="$(python3 -I -B "$H/prepare_host.py" --host-sha "$HOST_SHA")" || exit 1
cd "$OUT/Host" || exit 1
xcodegen generate --spec project.yml
xcodebuild -project AI08ConfigProbe.xcodeproj -scheme AI08ConfigProbe -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_UDID" -derivedDataPath "$OUT/DerivedData" \
  -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -project AI08ConfigProbe.xcodeproj -scheme AI08ConfigProbe -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM_UDID" -derivedDataPath "$OUT/DerivedData" \
  -resultBundlePath "$OUT/ProbeTests.xcresult" -disableAutomaticPackageResolution CODE_SIGNING_ALLOWED=NO test-without-building
```

原生清单为 AI-02 冻结的 **13 项合成单元测试**，加 **1 项清洁模拟器设置入口 UI 测试**。UI 用例只打开设置并确认开关关闭、添加配置可达且没有可发送的已配置项，不输入凭据、不主动截图、不触发真实 API。必须从真实结果核对用例数量及跳过、失败；不能把仅编译或 Windows 结构检查称为原生通过。若无此工具链或模拟器要求签名而未获独立授权，记录阻塞，不改签名/权限绕过。若使用获准的 GitHub 原生主机，**另需**独立分支、宿主完整 SHA、模式和标准免费 runner 的明确授权。此文件未更改或触发任何 workflow。

## iPhone 测试与安装风险

探针的独立测试 Bundle ID 默认为 `com.dhm.aienglishstudio.spike.ai08probe`，由构建设置 `AI08_PROBE_BUNDLE_ID` 提供。正式 App 的 `com.dhm.aienglishstudio.spike` 不变。不同 ID 通常会创建独立应用容器，也需要对应的安装/签名身份；同 ID 可能覆盖现有 App 并接触旧容器或凭据，不能擅自切回。**未批准 AI 专用打包、签名、安装或推送，当前没有 IPA**。所有 targets 均显式禁用签名；不得为“试一下”旋即改用有签名目标。以后由用户先确认测试设备、Bundle ID 与安装身份，不卸载正式 App、不清库。

原生放行后，用户在 iPhone 12 验证断网冷启动和默认开关；重新联网后自行在遮蔽输入框保存测试用 Key，核对别名与重启恢复，按两步确认先检查目录再发送一个最小问题。最小问答可能计费。记录成功、主动停止、停用/删除和离线状态，但只交接设备/系统、日期、版本、两个 SHA、模型和脱敏结果。不要上传真实密钥、问题、回复、屏幕录制或真实问答截图；不要在 XCUI 或收集系统附件时执行真实模型测试。详见 `docs/dev/AI-08-CONFIG-PROTOTYPE.md`。
