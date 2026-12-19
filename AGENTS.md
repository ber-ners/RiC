# AGENTS.md — RiC engineering boundaries

RiC is a local-first macOS menu bar app. These boundaries are non-negotiable for AI coding agents working in this repository.

## 1. Stable identity and storage

Never change `PRODUCT_BUNDLE_IDENTIFIER` (`com.lexicontext.app`), the `~/Library/Application Support/LexiContext/` data directory, or the Keychain service `com.lexicontext.app` without an explicit data / TCC / Keychain migration plan agreed in advance. These values are load-bearing for existing users' databases, macOS Accessibility permission, and stored credentials. 不要在没有明确的数据 / TCC / 钥匙串迁移方案前修改上述标识、数据目录或钥匙串 service。

## 2. SwiftData schema

Never edit persisted fields in `Maccy/Models/Learning/Schema/LearningSchemaV1.swift` directly. Add a new schema version and declare the migration in `LearningMigrationPlan`. 不要直接修改该文件里的持久化字段，新增 schema 版本并在 `LearningMigrationPlan` 中声明迁移。

## 3. Xcode project membership

Any add / rename / delete under `Maccy/LearningCore/` must be mirrored in `Maccy.xcodeproj/project.pbxproj`. CI checks normalized relative paths, `PBXFileReference`, `PBXBuildFile`, and `PBXSourcesBuildPhase` membership (and flags stale references) via `.github/scripts/check_learningcore_membership.py`; a missing or stale entry fails the build. 在 `Maccy/LearningCore/` 下新增、重命名、删除文件都必须同步到 `project.pbxproj`。

## 4. Upstream snapshot

Do not modify anything under `OriginalMaccy/`. It is the unmodified upstream Maccy snapshot kept for reference. 不要修改 `OriginalMaccy/`。

## 5. User-facing docs

When changing data flows, permissions, or user-visible behavior, update `PRIVACY.md`, `SECURITY.md`, and the `## [Unreleased]` section of `CHANGELOG.md` in the same change. 涉及数据流、权限或用户可见行为时，必须同步更新这三处文档。

## 6. Required verification

Run all of these before reporting completion. 完成前必须依次运行：

```sh
# LearningCore source membership & localization key parity (mirrors .github/workflows/ci.yml)
python3 .github/scripts/check_learningcore_membership.py
python3 .github/scripts/check_localization_keys.py

swift test
(cd ric-mcp && swift test)

xcodebuild -project Maccy.xcodeproj -scheme Maccy -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .build/xcode-derived \
  -only-testing:MaccyTests CODE_SIGNING_ALLOWED=NO test
```

Do not leave untracked build artifacts (`default.profraw`, `.DS_Store`, `.build/`) in the worktree. Do not merge into `master` or push unless asked. 不要留下未跟踪的构建产物，未经要求不要合并到 `master` 或推送。
