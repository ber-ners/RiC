## Summary / 变更摘要

<!-- Describe what changed and why. 简要说明改了什么、为什么改。 -->

## Type of change / 变更类型

- [ ] Bug fix / 修复
- [ ] Feature / 新功能
- [ ] UI/UX polish / 界面与交互优化
- [ ] Refactor / 重构
- [ ] CI / Docs / Governance / 工作流、文档或规范

## Checklist / 提交前检查

- [ ] Changes stay scoped; nothing under `OriginalMaccy/` was modified. / 改动范围收敛，未修改 `OriginalMaccy/`。
- [ ] Stable identity unchanged (`com.lexicontext.app`, `~/Library/Application Support/LexiContext/`, Keychain service). / 未修改稳定标识、数据目录与钥匙串 service。
- [ ] If SwiftData schema changed, added a new version & migration in `LearningMigrationPlan` (never edited `LearningSchemaV1.swift` persisted fields directly). / 若改动 SwiftData schema，已新增版本并声明迁移。
- [ ] Any add/rename/delete under `Maccy/LearningCore/` is mirrored in `Maccy.xcodeproj/project.pbxproj`. / `LearningCore` 增删改名已同步到 `project.pbxproj`。
- [ ] Updated `PRIVACY.md`, `SECURITY.md`, and `CHANGELOG.md` (`## [Unreleased]`) if data flow, permissions, or user-visible behavior changed. / 若涉及数据流、权限或用户可见行为，已同步更新三处文档。
- [ ] No secrets, signing certificates, large media, or build artifacts committed. / 未提交密钥、证书、大媒体文件或构建产物。

## Verification / 本地验证

```sh
python3 .github/scripts/check_learningcore_membership.py
python3 .github/scripts/check_localization_keys.py
swift test
(cd ric-mcp && swift test)
xcodebuild -project Maccy.xcodeproj -scheme Maccy -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/xcode-derived \
  -only-testing:MaccyTests CODE_SIGNING_ALLOWED=NO test
```

<!-- Paste test summary or UI screenshots if relevant. 可附测试结果摘要或界面截图。 -->
