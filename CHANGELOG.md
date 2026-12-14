# Changelog

## [1.6.0] - 2026-12-15
### Added
- **Large & Old Files** (`LargeFilesScanner` + `LargeFilesView` + `clicla large`): 100% local POSIX `getattrlistbulk` scanner with size, age, and file-kind filters, skipping `.app`/`.photoslibrary` packages and symlinks.
- **Project Build Artifacts** (`ProjectArtifactsScanner` + `ProjectArtifactsView` + `clicla projects`): detects `node_modules`, Rust `target`, Python `.venv`/`venv`, Swift `.build`, `Pods`, `.next`, and `.turbo` with project inactivity days and open-process detection.
- Expanded `DefaultRules` to 45+ built-in rules (Chrome, Arc, Brave, Firefox, Edge, Spotify, VS Code, Xcode Previews, DiagnosticReports, User Logs, Maven, Flutter/Pub, Composer, NuGet, LM Studio models, iOS Backups).
- 1-click **Clean Safe (Group A)** CTA on Dashboard & Menu Bar, `⌘R` Scan shortcut, and 100% RU/EN localization across all views.

### Performance
- Parallelized `DiskScanner.scanRoots` across top-level entries with lock-protected hardlink deduplication.
- Parallelized independent stages in `CliClaOrchestrator.runScan` (`async let` for APFS metrics, disk scan, open FDs, and installed apps graph).
- Reused `scannedNodes` cache in `RulesEngine.evaluate` to avoid redundant directory re-walks.

## [1.5.0] - 2026-12-15
### Added
- One-click GitHub Release download, SHA-256 + Ed25519 verification, `ditto` extraction, and detached `nohup` atomic self-update in `GitHubReleaseUpdater` and `UpdateSheetView`.
- GitHub Actions CI (`.github/workflows/ci.yml`) and Release (`.github/workflows/release.yml`) workflows, `scripts/generate-release-signing-key.sh`, and one-command `scripts/install-app.sh`.
- CLI commands `clicla agents` and `clicla doctor`, plus RU/EN localization across Overview metrics.

## [1.4.0] - 2026-12-15
### Added
- Native atomic updater `update.sh` (pure bash, `--check` JSON, `app.sha256` hashing, atomic `/Applications` swap with rollback, detached `nohup` relaunch).
- In-app dual updater: `LocalRepoUpdater` (streaming logs) and `GitHubReleaseUpdater` (on-disk version comparison, `restartRequired`, SHA-256 & Ed25519 verification) with `UpdateSheetView`.
- Single source of truth `VERSION` file verified against `CliClaVersion.current`.
- Agent-ready documentation structure (`CLAUDE.md`, `AGENTS.md`, `docs/STATUS.md`, `docs/architecture/`, `docs/features/`, `docs/development/`).

## [1.3.0] - 2026-12-15
### Added
- Runtime RU/EN interface language switcher in Settings.
- Direct Distribution signing & notarization script (`scripts/sign-and-notarize.sh`).
- Product landing page (`website/index.html`).

## [1.2.0] - 2026-12-15
### Added
- `LaunchAgentsManager` and Автозагрузка screen (`launchctl bootout` + Trash).
- Visual segmented Storage Map bar in Overview.
- Native macOS notifications (`NativeNotifier`), Launch at Login (`SMAppService`), `rules.json` export, and DMG packager (`scripts/build-dmg.sh`).

## [1.1.0] - 2026-12-15
### Added
- Lightweight `DiskMonitor` (`statfs`-delta polling without FSEvents storm) + Growth Monitor view.
- Smart `AppUninstaller` (`CFBundleIdentifier` / `Containers` / `LaunchAgents`).
- Expanded dev/AI rules (`uv`, `bun`, `pnpm`, `CoreSimulator`, `JetBrains`, `Ollama`, `Android SDK`, `docker system prune`), search, Reveal in Finder, and native `AppIcon.icns`.

## [1.0.0] - 2026-12-15
### Added
- Initial 6-stage `CliClaCore` engine, `clicla` CLI, and native macOS SwiftUI app.
