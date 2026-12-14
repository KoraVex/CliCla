# Changelog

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
