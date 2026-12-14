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
- **`Scanner/` (`DiskScanner`, `SystemMetricsCollector`, `ScanCacheStore`):** только чтение ФС и запись метаданных в `~/Library/Application Support/CliCla/cache.sqlite`. Никаких мутаций пользовательских файлов.
- **`Enricher/` (`ContextEnricher`, `InstalledAppsGraph`):** только сбор контекста (открытые дескрипторы процессов текущего пользователя `getuid()`, статус `.git`, граф `CFBundleIdentifier` + `mdfind` + `pkgutil` + `brew` + `PATH`).
- **`Rules/` (`RulesEngine`, `DefaultRules`):** детерминированная классификация (0 токенов). Поддерживает внешний оверрайд `~/Library/Application Support/CliCla/rules.json`.
- **`AI/` (`PrivacySanitizer`, `AIAnalyzer`):** сетевые запросы разрешены только после прохождения `PrivacySanitizer`. Передаётся ровно `SanitizedPayload.exactJSONString`.
- **`Safety/` (`SafetyGuard`):** последняя линия обороны, вызывается повторно внутри `ActionExecutor` непосредственно перед удалением (защита от TOCTOU).
- **`Executor/` (`ActionExecutor`, `AuditLogger`):** единственный модуль, выполняющий изменения на диске. Каждая операция (включая `Dry-Run`) фиксируется в `~/Library/Application Support/CliCla/audit.jsonl`.
- **`Monitor/` (`DiskMonitor`):** фоновый `statfs`-поллинг без `FSEvents`; дифф-скан запускается только при просадке свободного места.
- **`Uninstaller/` (`AppUninstaller`, `LaunchAgentsManager`):** точное сопоставление хвостов по `CFBundleIdentifier` и управление `~/Library/LaunchAgents`.
