# AI-02 配置验证专用通路

授权边界（2026-12-25）：用户另行选择“授权独立 AI-02 免费构建”。仅本独立验证分支可以在最终构建提交经审查、由负责人核实为准确 SHA 并推送后，启动一次官方标准免费 macOS 测试及未签名体验包。不是 P4.2 的 A/B/C，不授权正式产品集成、默认分支改动、自动签名、安装、发布或真实服务调用。

**三个 SHA**：构建提交为实际推送的完整 `GITHUB_SHA`（最终值在交付记录登记），源码检查固定宿主 `ab201f8b18e69eb4741ce1d3ebd9fe577c0d2fc2`、AI-02 组件 `4f0bc9b374c6f673f01d1a256664df7667f352ca`。编排脚本在构建提交运行；宿主在单独的临时 detached 工作树检出，准备脚本从上述 Git blob 精确暂存 10+3 个输入，不使用正在开发的 AI-03～05。旧的候选、工作树、旧 CI 与签名身份均不改变。

**一次性触发**：只有所有者 DH-M、仓库 ID 1501670139、所有者 ID 62165304、Public、首个 attempt、准确验证分支 `codex/ai02-config-probe-verify-r4` *首次创建*（before 为全零；非强推、删除、PR、tag、schedule、manual rerun）和标记提交才准入。只有 workflow 文件本身命中 paths 才触发；首次建立引用应由负责人普通 push 精确 SHA，勿创建 PR 或先推空分支。最后提交标题必须完整为 `Verify frozen AI-02 configuration probe [ai02-r4-free-once]`。后续普通 push、重新运行旧 job 都不能借用本授权。Linux 守卫必须先通过；分配 Mac 之后再次向 GitHub 官方 API 核对 Public、远端引用、actor、attempt、workflow、Run 和单一运行清单。两 job 只有 read 权限；短期 GitHub 自动 token 只做 checkout/API 读取，检出后不保留凭据、绝不向构建或 App 传入模型密钥。

**只有两种 runner**：Ubuntu 24.04 做前置静态检查，标准 `macos-15-intel` 做独立验证，分别 6/50 分钟，无矩阵、无并发测试、无自动重跑、不改账单。GitHub [计费说明](https://docs.github.com/en/billing/concepts/product-billing/github-actions)列明 Public 仓库标准 GitHub-hosted runner 免费；[runner 参考](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)用于核对标签。不要换到 larger/付费机器。本项未核定其它服务的费用；真实 DeepSeek 调用不属于 CI。

**证据**：锁 Xcode 16.4/16F6、iOS 18.5 SDK、XcodeGen 2.44.1 发布包 SHA-256。一次性新建合成 iPhone 12 模拟器；编译，运行 13 项配置单测和 1 项无密钥冷启动 UI 测试，核对 XCResult 全部精确名字及 Passed/0 skip，测试失败不得打包。随后同一源码 Release-iphoneos、严格核对独立 Bundle ID、ARM64 真设备平台、无签名/加密与 bundle 白名单。验证 IPA ZIP 内外文件字节与可执行权限；manifest 绑定源码和 XCResult 摘要、Run、IPA 大小/SHA-256、所有命名测试。成功保留单独的 IPA+manifest 和证据（7 天）；失败保留 GitHub 日志及已有的测试/编译证据，没有通过的 IPA。证据均来自合成数据，不能代替用户 iPhone 12 本地输入、明确发送及真实服务回执。

**本地或远端结果**：Windows 运行 `python -B prototypes/ai-assistant/ConfigProbeCI/test_gate.py`、冻结宿主结构与 AI-02 Windows 预检；仅作源码、策略、合成样例证明。推送前须另核远端分支不存在、仓库确为 Public 和现行规则允许。若角色、权限、runner 状态或组织规则不符则停止，不绕过。运行完成后必须通过 GitHub 官方 run/jobs/artifacts 逐项核对，实际下载与官方 digest/manifest 一致后方可交付。

## R2 修复来源

R1 run 51767357512 在 build-for-testing 前期因两个测试 target 的 PRODUCT_NAME 为空退出（未执行14项）。本通路是新的分支、新的工作流和新宿主。R1 原分支、日志及构建提交保持不变；R2 仅修复测试产品名与对应静态门禁，AI-02 产品源码不变。原生测试编译前记录真实 xcodebuild 展开的各 target 产物和模块设置，只有无冲突且符合测试宿主归属后才进入 13+1 验证。不得重跑原 SHA 或将技术修复视为真机连接通过。

## R3 修复来源

R2 run 51769960942 已通过三个目标产品名、模块名与输出唯一性核对，失败发生在 build-for-testing：Intel 模拟器上的 AI08Core 只有 x86_64，宿主却也要求 arm64 模拟器模块。R3 宿主只对 Debug+模拟器启用 active arch；专用 Intel 模拟器步骤在三个目标和依赖的同一条命令明确传入 ARCHS=x86_64 和 ONLY_ACTIVE_ARCH=YES；原生阶段核对 Xcode 展开结果、实际 SwiftPM 模块、三个已编译模拟器二进制和后续 Release iphoneos 的独立 arm64 设置。本地结构通过不能替代 Xcode 执行；R1/R2 失败及其分支均保留。

## R4：原生测试按 Xcode 默认执行一遍

R3 run 51771971194 证明 Debug 三目标/SwiftPM 模拟器架构一致且 build-for-testing 成功。测试未启动，XCResult 为参数诊断“Must specify -test-iterations with more than 1 iteration.”。本轮仅移除多余的 `-test-iterations 1`；不改为 2、不重试失败测试、不循环、不筛选或跳过测试。test-without-building 运行一次；原 13 单测 + 1 UI 的名称、全部 Passed、零跳过/失败、真实 Release 与 IPA 完整门禁均不变。冻结宿主和组件仍相同。只授权这一次新 SHA 的 R4 运行，不包括后续构建。
