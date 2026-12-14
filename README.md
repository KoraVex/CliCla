# CliCla

AI-native macOS disk auditor and safe cleaner for modern developer & AI stacks.

## Architecture

6-stage pipeline built in pure Swift 6 + SwiftUI (zero external package dependencies):

1. **DiskScanner** — Fast POSIX `getattrlistbulk` traversal with hardlink deduplication (`ATTR_CMN_FILEID`), honest 3-metric APFS reporting (Physical Used, Snapshots/Purgeable, Estimated Reclaimable), and SQLite metadata caching.
2. **ContextEnricher** — Detects open file descriptors (`proc_pidinfo` for current UID), dirty `.git` repositories, and builds an `InstalledAppsGraph` (`CFBundleIdentifier`, `CFBundleExecutable`, `TeamID`, `mdfind`, `pkgutil`, `brew`, `PATH`).
3. **RulesEngine** — Deterministic JSON rule engine for dev/AI/macOS caches, installers, empty directories, and graph-verified app leftovers.
4. **PrivacySanitizer + AIAnalyzer** — Strict PII redaction & byte-exact Payload Inspector before classifying unmatched "gray zone" folders via Cloud BYOK (OpenAI / Anthropic / Gemini / OpenRouter) or local Ollama / LM Studio endpoint, with SQLite verdict caching.
5. **SafetyGuard** — Enforces Hard StopList (`realpath()`), symlink/TOCTOU checks, dirty-git & open-FD downgrades, and **LLM Risk Cap** (AI-only verdicts never exceed Risk B).
6. **ActionExecutor** — Typed adapters: `MoveToTrash`, `DirectUnlink` (`O_NOFOLLOW`, `chflags nouchg`, `chmod u+w`), `NativeCommandAdapter` (`brew`, `simctl`, `tmutil`, `docker`, `brctl`), `LaunchdAdapter` (`launchctl bootout`), Dry-Run, Shell Script export, and persistent JSONL Audit Log.

## Quick Start

```bash
# Run tests
swift test

# Run CLI audit (read-only dry-run)
swift run clicla scan

# Preview exact sanitized AI payload without sending anything
swift run clicla payload-preview

# Launch native SwiftUI app
swift run CliClaApp

# Build standalone CliCla.app bundle
./scripts/build-app.sh
```
