# CliCla — Design Specification (v0.9 / v1.0)

**Date:** 2026-12-15  
**Platform:** macOS 14+ (Apple Silicon & Intel), Swift 6 + SwiftUI  
**Distribution:** Direct Distribution (Developer ID + Notarization + Full Disk Access)  
**Target:** Commercial & power-user AI-native macOS disk cleaner focused on modern dev & AI ecosystems.

---

## 1. Architecture & 6-Stage Pipeline

```
SwiftUI App / CLI (`clicla`)
        │
        ▼
1. DiskScanner          (getattrlistbulk + hardlink dedup + APFS snapshots/Purgeable/iCloud + SQLite cache)
        │
        ▼
2. ContextEnricher      (proc_pidinfo open FDs for current UID, .git dirty check, InstalledAppsGraph)
        │
        ▼
3. RulesEngine          (Deterministic JSON rules + BundleID/pkgutil/brew/PATH leftover graph → Risk A/B/C)
        │
        ▼  (unmatched "gray zone" >= 50 MB)
4. PrivacySanitizer     (PII redaction, blocked personal dirs, project anonymization, byte-exact Payload Inspector)
   + AIAnalyzer         (Cloud BYOK/proxy or user's local Ollama/LM Studio endpoint + SQLite verdict cache)
        │
        ▼
5. SafetyGuard          (Hard StopList via realpath(), symlink/TOCTOU checks, LLM Risk Cap <= B, dirty-git/open-FD guard)
        │
        ▼
6. ActionExecutor       (MoveToTrash, DirectUnlink with O_NOFOLLOW + chflags nouchg + chmod u+w,
                         NativeCommandAdapter [brew/simctl/tmutil/docker/brctl], LaunchdAdapter, Dry-Run, AuditLog)
```

---

## 2. Core Engineering Invariants

1. **Honest APFS Metrics:** UI and CLI report 3 separate metrics:
   - *Physically Used* (`volumeTotalCapacity - volumeAvailableCapacity`)
   - *Snapshots & Purgeable* (`volumeAvailableCapacityForImportantUsage - volumeAvailableCapacity` + `tmutil listlocalsnapshots`)
   - *Estimated Reclaimable* (marked `~` when clones or open file descriptors are detected)
2. **Hardlink Deduplication:** `DiskScanner` tracks `(st_dev, ATTR_CMN_FILEID)` for files with `linkCount > 1` to avoid double-counting.
3. **Zero PII Leak to Cloud AI:**
   - `/Users/<name>` → `~`
   - Paths inside `~/Documents`, `~/Desktop`, `~/Downloads`, `~/Pictures`, `~/Movies`, `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube` are **never** sent to cloud AI.
   - Custom project directories outside `~/Library`, `~/.cache`, `/opt`, `/usr/local` are anonymized to `<PROJECT_DIR>/<leaf>`.
   - Email/UUID/token-like segments are redacted.
   - `Payload Inspector` displays the **exact byte buffer** that will be transmitted.
4. **Determinism Over AI (LLM Risk Cap):**
   - Any item classified solely by AI is strictly capped at **Risk B (Review)**.
   - Auto-selectable **Risk A (Safe)** requires deterministic `RulesEngine` verification + no open FDs + no dirty `.git` repo.
5. **Safe Deletion:**
   - Hard StopList verified via `realpath()` right before any action.
   - Direct deletion uses `O_NOFOLLOW` traversal, clears `UF_IMMUTABLE` (`chflags nouchg`) and adds `u+w` on read-only caches (e.g., Go module cache).
   - Native Trash (`FileManager.trashItem`) replaces custom APFS quarantine folders.
   - Specialized cleanups delegate to native CLIs (`brew cleanup`, `xcrun simctl delete unavailable`, `tmutil deletelocalsnapshots`, `docker system prune`, `brctl evict`).
   - `LaunchAgents` use `launchctl bootout gui/<uid>/<label>`.
6. **User-Space Scope in v1.0:**
   - v1.0 runs 100% in user-space with Full Disk Access (no root XPC daemon).
   - Privileged root helper (`SMAppService` + XPC) and Menu Bar `statfs`-delta monitor are scheduled for v1.1.

---

## 3. Release Roadmap

- **v0.9 (Core + CLI):** `CliClaCore` Swift Package + `clicla` CLI (`scan`, `analyze`, `clean`, `export-script`, `history`) + unit test suite.
- **v1.0 (Native macOS App):** `CliClaApp` SwiftUI interface with 3 APFS metrics, Risk A/B/C triage, Payload Inspector, Dry-Run, Shell Script Export, and Audit Log.
- **v1.1 (Guard & Uninstaller):** `statfs`-delta Menu Bar monitor (no FSEvents storm) + Smart Uninstaller with root XPC helper.
