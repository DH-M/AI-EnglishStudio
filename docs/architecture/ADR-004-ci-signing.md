# ADR-004：CI 与个人签名

状态：Spike 方案。候选 GitHub Actions 标准 macOS、使用用户已有 Mac 或另租云 Mac。Windows 不是 iOS 编译器；先选私有 GitHub 仓库的短时 macOS 任务，明确选择 Xcode/Simulator，产出测试日志，无签名构建。成本为私有仓库 macOS Runner 配额。若 Runner 不可用或必须付费，再评估自有/租用 Mac；不替用户开通付费或签名。真机签名、分发和构建验证分开，不能从 Simulator 通过推导 IPA 可安装。
