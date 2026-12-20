# 贡献指南

请用合成样本复现问题，提交前阅读 [安全说明](SECURITY.md)。禁止使用真实订阅作为测试数据。

## 修改和验证

1. 修改 `src/yaml`、`src/ps1` 或 `src/sh`。运行 `bash build.sh` 更新根目录的两个 YAML 模板和三份部署脚本，连同源文件一起提交。Windows 事件助手单独编译。
2. 运行 `bash build.sh --check` 和 `git diff --check`。保持 LF。生成的 Windows 安装器保留 UTF-8 BOM，便于 Windows PowerShell 5.1 解析。
3. 按 [CI 工作流](.github/workflows/ci.yml) 在临时目录构造假订阅，设置独立的 `--clash-dir` 并跳过系统变更。运行内核检查及 `tests/check_profiles.py`。Windows 的脚本也须在 Windows PowerShell 5.1 下通过解析。
4. 在 PR 中说明用户可见行为、变更范围、失败时的回退方式和已验证系统。将语法检查、模拟测试、内核检查与实际联网结果分开记录。

新增下载依赖时固定版本和校验值。动作引用使用完整提交 SHA。禁止给普通构建授权仓库写权限。涉及系统路由或持久化操作时，说明安装位置、启动条件、停用方法与所需权限。
