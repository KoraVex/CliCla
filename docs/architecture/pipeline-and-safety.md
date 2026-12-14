# Архитектура пайплайна и границы безопасности

## 6-слойный пайплайн `CliClaCore`

```
SwiftUI App (`CliClaApp`) / CLI (`clicla`)
        │
        ▼
1. DiskScanner           (getattrlistbulk + hardlink dedup + 3 APFS metrics + SQLite cache)
        │
        ▼
2. ContextEnricher       (proc_pidinfo open FDs [current UID], .git dirty/unpushed, InstalledAppsGraph)
        │
        ▼
3. RulesEngine           (Deterministic JSON rules + BundleID/pkgutil/brew/PATH leftover graph)
        │
        ▼  (unmatched "gray zone" >= 50 MB)
4. PrivacySanitizer      (PII redaction, blocked personal dirs, byte-exact Payload Inspector)
   + AIAnalyzer          (BYOK Cloud or user's Ollama/LM Studio + SQLite verdict cache)
        │
        ▼
5. SafetyGuard           (Hard StopList via realpath(), LLM Risk Cap <= B, dirty-git/open-FD guards)
        │
        ▼
6. ActionExecutor        (MoveToTrash, DirectUnlink [O_NOFOLLOW + chflags nouchg + chmod u+w],
                          NativeCommandAdapter [brew/simctl/tmutil/docker], LaunchdAdapter, Dry-Run, AuditLog)
```

## Границы и ответственность модулей
- **`Scanner/` (`DiskScanner`, `SystemMetricsCollector`, `ScanCacheStore`, `LargeFilesScanner`, `DuplicatesScanner`, `ProjectArtifactsScanner`, `LocalAIModelsScanner`, `VMImagesScanner`, `SpaceLensScanner`, `APFSExtentAnalyzer`):** параллельный read-only обход ФС (`getattrlistbulk`, `O_NOFOLLOW`, кооперативная отмена `ScanCancellationToken`, `F_LOG2PHYS_EXT` для APFS-клонов) и запись метаданных в `~/Library/Application Support/CliCla/cache.sqlite`. Никаких мутаций пользовательских файлов (кроме явного вызова `evictUbiquitousItem` для iCloud-выгрузки по кнопке).
- **`Enricher/` (`ContextEnricher`, `InstalledAppsGraph`):** только сбор контекста (открытые дескрипторы процессов текущего пользователя `getuid()`, статус `.git`, граф `CFBundleIdentifier` + `mdfind` + `pkgutil` + `brew` + `PATH`).
- **`Rules/` (`RulesEngine`, `DefaultRules`):** 45+ детерминированных правил (0 токенов) с переиспользованием кэша `scannedByPath`. Поддерживает внешний оверрайд `~/Library/Application Support/CliCla/rules.json`.
- **`AI/` (`PrivacySanitizer`, `AIAnalyzer`):** сетевые запросы разрешены только после прохождения `PrivacySanitizer`. Передаётся ровно `SanitizedPayload.exactJSONString`.
- **`Safety/` (`SafetyGuard`, `IgnoreListStore`):** последняя линия обороны, вызывается повторно внутри `ActionExecutor` непосредственно перед удалением (защита от TOCTOU). `IgnoreListStore` хранит пользовательские исключения в `~/Library/Application Support/CliCla/ignore.json` (общий для GUI и CLI).
- **`Executor/` (`ActionExecutor`, `AuditLogger`):** единственный модуль, выполняющий изменения на диске. Каждая операция (включая `Dry-Run`) фиксируется в `~/Library/Application Support/CliCla/audit.jsonl`.
- **`Monitor/` (`DiskMonitor`):** фоновый `statfs`-поллинг без `FSEvents`; дифф-скан запускается только при просадке свободного места.
- **`Uninstaller/` (`AppUninstaller`, `LaunchAgentsManager`):** точное сопоставление хвостов по `CFBundleIdentifier`, мягкое закрытие (`NSRunningApplication.terminate()`) и управление `~/Library/LaunchAgents`.
- **`CliClaApp/CliClaAppIntents.swift`:** нативная интеграция с Apple Shortcuts и Spotlight (`AppIntents`).
