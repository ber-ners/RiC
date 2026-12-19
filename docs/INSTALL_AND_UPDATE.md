# Install, Update, Uninstall, and Version Compatibility

This document covers the macOS **RiC app** and the native **`ric` Agent CLI**: minimal setup, upgrade paths, safe uninstall, and how the two components stay compatible with the same local data.

Both components are local-first and share exactly one data location:

- Bundle identifier: `com.lexicontext.app`
- Data directory: `~/Library/Application Support/LexiContext/`
- Keychain service (app AI key only): `com.lexicontext.app`
- Stores: `Learning.sqlite` and `Lexicon.sqlite`
- CLI write lock: `<data-dir>/.ric-write.lock`
- External-change notification: `com.lexicontext.app.dataDidChange` (local Darwin notification, no payload)

Those identifiers are compatibility boundaries and are not changed by CLI installation, updates, or uninstallation.

---

## 1. Install

### RiC macOS app

Requirements: macOS 14 or later (release builds are produced on macOS 26 per CI). Minimal path:

1. Download the latest `.zip` or `.dmg` from [GitHub Releases](https://github.com/ber-ners/RiC/releases/latest).
2. Verify the download against the release's `SHA256SUMS.txt`:
   ```sh
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Open the app and move it to `/Applications` (or your preferred app folder). If the build uses the self-signed certificate, Gatekeeper may require right-click → Open; Developer ID releases are notarized when notary secrets are configured (see `SECURITY.md`).
4. Launch RiC once to let SwiftData create/validate the stores. Grant Accessibility only if you use selection capture.
5. Optional: install a bundled lexicon from **Lexicons** in the app, or with the CLI (`ric lexicon install cet4`).

No administrator password is requested by the app or by CLI installation. App data is created in `~/Library/Application Support/LexiContext/` on first launch.

### `ric` CLI (minimal setup, no sudo)

Requirements to build: macOS 14+, Swift 6 toolchain (Xcode or Command Line Tools). No third-party packages or daemons.

From the repository root:

```sh
scripts/install-ric-cli.sh
export PATH="$HOME/.local/bin:$PATH"
```

What the installer does:

1. Runs `swift build -c release --product ric` (pass `--skip-build` to reuse an existing release build).
2. Checks the host is macOS and the built binary passes `ric --version`.
3. Installs atomically under `<prefix>` (default `~/.local`, override with `--prefix <dir>` or `PREFIX=...`):
   - `<prefix>/bin/ric` → symlink to `../libexec/ric/ric`
   - `<prefix>/libexec/ric/ric` — executable
   - `<prefix>/libexec/ric/LexiContextCore_RiCCLIKit.bundle` — bundled ECDICT lexicons (required for `lexicon install`)
   - `<prefix>/libexec/ric/INSTALL.json` — installer marker (version, prefix, timestamp)
   - `<prefix>/share/ric/SKILL.md`, `LICENSE`, `THIRD_PARTY_NOTICES.txt`
4. Replaces an existing managed install via staging + rollback; refuses to overwrite an unrelated `<prefix>/bin/ric` unless `--force` is passed.
5. Never requests `sudo`; a non-writable prefix fails with a clear error.

Manual/minimal run without installing:

```sh
swift build -c release --product ric
.build/release/ric version
```

`.build/release/ric` works in place because `.build/release/LexiContextCore_RiCCLIKit.bundle` sits next to it. **If you copy the binary elsewhere, copy `LexiContextCore_RiCCLIKit.bundle` next to the real executable too.** A missing bundle no longer crashes: `ric lexicon install <builtin>` returns structured `LEXICON_UNAVAILABLE` (exit 4) with a reinstall hint. All other commands work without the bundle.

To make `SKILL.md` available to an agent runtime that loads skills from a directory, copy `SKILL.md` there, for example:

```sh
mkdir -p ~/.config/opencode/skills/ric
cp SKILL.md ~/.config/opencode/skills/ric/SKILL.md
```

### CLI first-run setup

The CLI and app are independent; either can initialize the store:

```sh
ric version                      # CLI + schema compatibility contract
ric doctor                       # read-only; shows missing store without creating it
ric init                         # explicit creation of missing Learning.sqlite/Lexicon.sqlite
ric doctor                       # now valid=true
ric lexicon install cet4         # optional bundled lexicon
```

- If the app already ran once, `ric init` validates the existing stores and creates nothing (`createdLearningDatabase=false`, `createdLexiconDatabase=false`).
- If the app is not running, `ric` works directly against the SQLite files; no app launch or daemon is required.
- Use `--data-dir <path>` or `RIC_DATA_DIR` to test/use another directory without touching the default data.

---

## 2. Update

### RiC app

- **In-app update:** **Settings → Version & Update** checks GitHub Releases over HTTPS (manual, or opt-in launch/daily/weekly). A newer release offers **Download & Verify** or **Auto Install**; downloads are capped at 256 MB, verified against the GitHub REST `asset.digest` (SHA-256), and the extracted app must pass macOS code-signature validation before staged replacement. RiC verifies the staged copy again before moving the old app. If installation or the launch request fails, RiC attempts to restore the old app. If startup is unconfirmed after 60 seconds, it leaves both copies in place. To recover, quit RiC, show hidden files in Finder (⌘⇧.), and look beside the app for `.RiC-Update-<UUID>/previous.app`. Move the failed app aside before restoring the backup as `RiC.app`. This restores only the app bundle, not a database snapshot. Non-writable install folders fall back to manual download without elevation.
- **Manual update:** download the new `.zip`/`.dmg`, verify `SHA256SUMS.txt`, quit RiC, replace the app, and relaunch. Preserve the same bundle ID and data directory so existing data and Accessibility authorization remain associated.
- **Schema migrations:** future app versions that change the SwiftData schema must add a new schema version + migration in `LearningMigrationPlan` and migrate SwiftData stores when the app opens them. The CLI never performs schema migrations.

### `ric` CLI

- **Recommended:** update the checkout (for example `git pull` on the desired branch/tag), then re-run `scripts/install-ric-cli.sh`. The script rebuilds, stages, atomically swaps `<prefix>/libexec/ric`, rewrites the `bin/ric` symlink, verifies `--version`, and restores the previous files if any step fails. A successful upgrade also cleans stale `.ric-old.*` backups left by previously interrupted upgrades in both `<prefix>/bin` and `<prefix>/libexec/ric`. Installed skill/license copies under `<prefix>/share/ric/` are refreshed from the checkout.
- **No auto-update:** the CLI makes no network requests and has no background updater. Updating is an explicit build/reinstall action from a trusted checkout.
- **Release packaging status:** the current CLI is distributed as source in this repository (SwiftPM product `ric`); it is not embedded in the macOS app bundle, and release artifacts are produced by the app release workflow. If you need a prebuilt CLI in the future, package **both** the `ric` executable and `LexiContextCore_RiCCLIKit.bundle` together and publish checksums/signatures. Do not distribute a lone binary.
- **Update order with the app:** update the app first if a new app version migrates stores; if the CLI reports `SCHEMA_INCOMPATIBLE` after an app update, update/reinstall the CLI to a version supporting the new schema before retrying writes. Do not delete or downgrade stores to silence a schema error.

---

## 3. Uninstall

### `ric` CLI

```sh
scripts/uninstall-ric-cli.sh
```

The script:

- Verifies `<prefix>/libexec/ric/INSTALL.json` (or requires `--force`) and removes only the symlink created by the installer, the `libexec/ric` installation, and `<prefix>/share/ric` files.
- Refuses to remove an unrelated `<prefix>/bin/ric` unless `--force`.
- **Keeps** `~/Library/Application Support/LexiContext/` (or `RIC_DATA_DIR`) by default. Pass `--purge-data --yes` to delete the data directory as well; purge refuses `/`, `$HOME`, ancestors of `$HOME`, and directories that neither are named `LexiContext` nor contain `Learning.sqlite`/`Lexicon.sqlite` (`--force` only affects CLI file removal, not this data-deletion guard).
- If you copied `SKILL.md` to an agent skill directory, pass `--skill-dir <dir>` to remove that copy (the script removes only `<dir>/SKILL.md`).
- Never touches the macOS Keychain (`com.lexicontext.app`) or the RiC app.
- Is idempotent when nothing is installed under the prefix.

### RiC app and all data

1. Quit RiC.
2. Delete the app from `/Applications` (or wherever it was installed).
3. Optionally delete the data directory:
   ```sh
   rm -rf "$HOME/Library/Application Support/LexiContext"
   ```
   This permanently removes `Learning.sqlite`, `Lexicon.sqlite`, local backups (`Learning.sqlite.manual-*`, `pre-restore-*`, `corrupted-*`), and the CLI `.ric-write.lock`. Back up anything you want to keep first.
4. The optional DeepSeek API key is stored in Keychain under service `com.lexicontext.app`; deleting the app does not remove it. Remove it manually in **Keychain Access** if desired.
5. Revoke Accessibility permission for RiC in **System Settings → Privacy & Security → Accessibility** if it is no longer needed.

Uninstalling the CLI alone never removes app data. Uninstalling the app alone leaves the CLI and data; the CLI continues to work standalone.

---

## 4. Version compatibility

### Contract

| Dimension | Current value | Source of truth | Mismatch behavior |
| --- | --- | --- | --- |
| CLI version | `0.3.0` | `CLIVersion.current`, aligned with app `MARKETING_VERSION`; shown by `ric version` and `ric --version` | Informational; no automatic update |
| CLI command schema | `1` | `ric schema` (`commandSchemaVersion`) | Bump when command/option JSON contract changes incompatibly |
| Learning SwiftData schema | `1.0.0` (`LearningSchemaV1`) | Read-only `Z_METADATA` inspection (`NSStoreModelVersionIdentifiers`, entity hash keys) | CLI rejects with `SCHEMA_INCOMPATIBLE` exit 4; no open/migration/rewrite |
| Lexicon SQLite schema | `user_version = 1` | `PRAGMA user_version`, `lexicon_entries`/`lexicon_transitions` columns | CLI rejects with `SCHEMA_INCOMPATIBLE` exit 4; no migration |
| Bundle identifier / data dir / Keychain service | `com.lexicontext.app` / `LexiContext` / `com.lexicontext.app` | App and CLI constants | Not changed outside an explicit migration plan |

### Compatibility checks

```sh
ric version      # machine-readable versions + default data dir
ric doctor       # validates both stores and reports schema versions/problems without writing
ric schema       # command contract for the installed CLI
```

Exit codes relevant to compatibility:

- `4` (`SCHEMA_INCOMPATIBLE`, `DATABASE_NOT_INITIALIZED`, `CORRUPT_DATABASE`, `LEXICON_UNAVAILABLE`): data or resource contract not satisfied; do not retry blindly or edit databases manually.
- `5` (`DATABASE_LOCKED`, `READ_ONLY_SESSION`): concurrency/access state; retry after the other writer finishes or use a writable session.
- `6` (`WRITE_FAILED`): save failed and rolled back; inspect `ric doctor` and backups.

### Evaluation summary

| Scenario | Result | Notes / minimal steps |
| --- | --- | --- |
| Fresh Mac, app only | Works | Download/verify app, launch once; stores auto-created by app. |
| Fresh Mac, CLI only | Works | Install Swift toolchain + `scripts/install-ric-cli.sh`; `ric init`; no app required. |
| App already installed, add CLI | Works | `ric doctor` reports `valid=true`; no migration or re-init. |
| CLI initialized first, then launch app | Works | Stores use the exact `LearningSchemaV1`/Lexicon schema the app expects; app opens them normally. |
| App running while CLI reads | Safe | Read-only sessions; no write lock needed. |
| App running while CLI writes | Supported with caveats | CLI takes `.ric-write.lock`, saves, and posts `dataDidChange`; app rolls back and refreshes versions. The app does not participate in the CLI lock, so avoid concurrent edits to the same records; retry `DATABASE_LOCKED`/`WRITE_FAILED`. |
| App updated with new schema, old CLI | Fails safely | CLI preflight returns `SCHEMA_INCOMPATIBLE` exit 4 without touching data; reinstall updated CLI. |
| CLI updated, app older than store schema | Fails safely | CLI requires the supported schema version; update the app to migrate stores first. |
| CLI binary copied without resource bundle | Degraded safely | All commands work except `lexicon install`, which returns `LEXICON_UNAVAILABLE` exit 4; install with script or copy bundle next to executable. |
| CLI reinstall/update | Atomic with rollback | Staged libexec swap + symlink swap + `--version` check; old files restored on failure. |
| CLI uninstall | Safe/idempotent | Removes managed files only; data kept unless `--purge-data --yes`; Keychain/app untouched. |
| App uninstall | Manual, data preserved by default | Delete app; separately remove data directory and Keychain item if desired. |
| Offline/network-free operation | Works | Neither CLI commands nor install/update scripts make network requests. |

### Known boundaries

- `ric` is not bundled inside the `.app`; installing/updating the app does not install/update the CLI and vice versa. Keep CLI version aligned with the app release you use.
- The CLI supports the current exact schema versions; it does not run SwiftData or Lexicon migrations. A future schema bump requires updating the CLI targets/facade and its validator constants together with the app migration.
- The write lock coordinates CLI processes; SwiftData app writes rely on SQLite locking and the app's own persistence failure handling. Do not run long write batches while editing the same data in the app.
- Exported files and backups are local plain files; uninstall/purge removes only the default data directory (or `RIC_DATA_DIR`). Exports you wrote elsewhere, manually copied backups, and Keychain items must be cleaned up separately.
