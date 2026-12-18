# FileCleanup: Windows scheduled file retention utility

A two-file Windows utility for deleting files by **last-modified date**. `FileCleanup.bat` launches `FileCleanup.ps1` (Windows PowerShell 5.1+) and forwards named `KEY=VALUE` arguments. Designed for Windows Task Scheduler.

> **Safety:** File deletion is permanent (not sent to Recycle Bin). `DRY_RUN=Y` is the default. Test against a disposable folder and review `LOG_MODE=DETAILED` output before enabling deletion. The scripts have not been validated on a Windows host in this environment.

## Installation

1. Place `FileCleanup.bat` and `FileCleanup.ps1` in the **same folder**, e.g. `C:\Scripts\FileCleanup`.
2. Ensure the account running the task can read both scripts, list the target folder, delete eligible files (when enabled), and write to the log folder.
3. Run from **Command Prompt** or configure Task Scheduler to call the `.bat` file. Quote the **whole** `KEY=VALUE` argument if it includes spaces or semicolons.

## Syntax

```cmd
FileCleanup.bat "TARGET_DIRECTORY=C:\Temp" AGE=30 AGE_UNIT=DAYS [OTHER_KEY=VALUE ...]
```

Parameter names are case-insensitive. Supply each setting as a separate argument; do not put spaces around `=`. `TARGET_DIRECTORY` and `AGE` are required. Other parameters are optional.

## All parameters

| Name | Default | Meaning |
|---|---|---|
| `TARGET_DIRECTORY` | **Required** | Existing folder containing files to clean. Drive and share roots are rejected. |
| `FILE_PATTERNS` | `*.*` | One or more filename wildcard patterns separated by `;`, e.g. `*.log;*.tmp`. `*.*` is treated as **all files**, including extensionless files. |
| `AGE` | **Required** | Non-negative whole-number retention interval. |
| `AGE_UNIT` | `DAYS` | `DAYS` or `MONTHS`. Uses calendar dates, not a fixed 30-day month. |
| `RECURSIVE` | `N` | `Y` includes subfolders; `N` only scans the target folder. Junction/symlink folders are not traversed. |
| `DRY_RUN` | `Y` | `Y` previews matching files; `N` actually deletes them. See log-retention caveat below. |
| `LOG_MODE` | `SUMMARY` | `NONE` (no log file), `SUMMARY` (counts, settings, errors), or `DETAILED` (also per-file actions, paths, dates and sizes). Console output remains even with `NONE`. |
| `LOG_DIRECTORY` | `Logs` beside the `.ps1` | Folder for timestamped `FileCleanup_*.log` files. Created if necessary. Automatically excluded from file cleanup if nested within the target. Must not equal the target itself. |
| `LOG_RETENTION_DAYS` | `90` | Delete old `FileCleanup_*.log` files in the log directory after this many elapsed days. `0` disables log rotation. Only runs if logging is enabled. |
| `EXCLUDED_DIRECTORIES` | Empty | `;`-separated folder paths to exclude from traversal. Can be relative to the target (`Archive;Protected`) or absolute paths **inside** the target. |
| `MINIMUM_AGE_DAYS` | `0` | Extra safeguard: if greater than zero, a candidate must also be at least this many **elapsed** days old, measured from its last-modified timestamp. `0` disables the extra check. |
| `MAX_DELETE_FILES` | `10000` | Abort before deleting target files if the preflight eligible-file count exceeds this limit. `0` allows no eligible files. |
| `DELETE_EMPTY_FOLDERS` | `N` | With `Y` and `DRY_RUN=N`, remove empty visited subfolders after file deletion. Never remove the target folder. |

## How retention dates work

A file qualifies when its **last-modified calendar date is on or before the inclusive cutoff date**. The cutoff is the local run date minus `AGE` days or calendar months.

- Run on **1 June 2026**, `AGE=3 AGE_UNIT=MONTHS`: files modified **on or before 1 March 2026** qualify, including any time on 1 March.
- Run on **15 June 2026**, `AGE=3 AGE_UNIT=MONTHS`: files modified on or before **15 March 2026** qualify.
- Run on **31 May 2026**, `AGE=3 AGE_UNIT=MONTHS`: cutoff is **28 February 2026**.
- `MINIMUM_AGE_DAYS=7` applies an **additional** seven-day elapsed-time restriction, not a replacement for the main cutoff.

## Examples

### 1. Preview three-month-old FME logs with detailed logging

```cmd
FileCleanup.bat "TARGET_DIRECTORY=D:\FME\Logs" "FILE_PATTERNS=*.log;*.tmp" AGE=3 AGE_UNIT=MONTHS RECURSIVE=Y DRY_RUN=Y LOG_MODE=DETAILED "LOG_DIRECTORY=D:\Maintenance\Logs"
```

### 2. Delete CSV exports older than 30 days, summary logging

```cmd
FileCleanup.bat "TARGET_DIRECTORY=D:\GIS\Exports" FILE_PATTERNS=*.csv AGE=30 AGE_UNIT=DAYS RECURSIVE=N DRY_RUN=N LOG_MODE=SUMMARY "LOG_DIRECTORY=D:\Maintenance\Logs"
```

### 3. Production example with exclusions and safeguards

```cmd
FileCleanup.bat "TARGET_DIRECTORY=D:\FME\Temp" "FILE_PATTERNS=*.log;*.tmp" AGE=3 AGE_UNIT=MONTHS RECURSIVE=Y DRY_RUN=N LOG_MODE=SUMMARY "LOG_DIRECTORY=D:\Maintenance\Logs" "EXCLUDED_DIRECTORIES=Archive;Protected" MINIMUM_AGE_DAYS=7 MAX_DELETE_FILES=10000 LOG_RETENTION_DAYS=90 DELETE_EMPTY_FOLDERS=N
```

### 4. Preview all files older than one year without creating log files

```cmd
FileCleanup.bat "TARGET_DIRECTORY=D:\Processing\Old" "FILE_PATTERNS=*.*" AGE=12 AGE_UNIT=MONTHS RECURSIVE=Y DRY_RUN=Y LOG_MODE=NONE
```

## Windows Task Scheduler

- **Program/script:** `C:\Scripts\FileCleanup\FileCleanup.bat`
- **Add arguments:** paste the named arguments from an example, **without** the batch filename.
- **Start in:** `C:\Scripts\FileCleanup`
- Use a service account with appropriate NTFS/share permissions. Prefer UNC paths to mapped drives. Configure the task to **not start a second instance while one is running**.
- Begin with `DRY_RUN=Y`; inspect the detailed log before changing to `DRY_RUN=N`.

## Log content and exit codes

Logs are named `FileCleanup_YYYYMMDD_HHMMSS_mmm_PID.log` in `LOG_DIRECTORY`.

- `SUMMARY`: start parameters, cutoff, exclusions, examined and eligible counts, deleted count/bytes, errors, duration and status.
- `DETAILED`: summary plus `WOULD_DELETE` or `DELETED` entries for each candidate, including full path, last-modified timestamp and size.
- `NONE`: no log file; messages still go to the console.

| Exit code | Meaning |
|---|---|
| `0` | Success or completed dry run. |
| `2` | Invalid configuration or unexpected processing error. |
| `3` | Eligible-file count exceeded `MAX_DELETE_FILES`; no target files deleted. |
| `4` | One or more deletion, empty-folder or log-retention failures. |

## Troubleshooting

| Symptom | Check |
|---|---|
| No eligible files | File `LastWriteTime`, cutoff, `FILE_PATTERNS`, `RECURSIVE`, exclusions and `MINIMUM_AGE_DAYS`. |
| Task succeeds manually but fails when scheduled | Run-as identity, permissions, task **Start in**, network/UNC access and Windows PowerShell availability. |
| No log file | `LOG_MODE=NONE`, log directory permissions, or failure during validation before log creation. |
| `DELETE_FAILED` / access denied | NTFS delete permissions, open file handles, antivirus and read-only files. `-Force` cannot bypass access controls. |
| Exit code `3` | Inspect preflight eligible count and patterns before increasing `MAX_DELETE_FILES`. |
| Empty folders remain | `DELETE_EMPTY_FOLDERS=N`, `DRY_RUN=Y`, non-empty folders or `RECURSIVE=N`. |

### Important limitations

- **Dry-run does not delete target files, but it can still delete old utility log files** through `LOG_RETENTION_DAYS`. For a fully non-destructive test, use `LOG_RETENTION_DAYS=0` or a separate test log directory.
- Log rotation affects files named `FileCleanup_*.log` in `LOG_DIRECTORY`; keep unrelated files out of this naming pattern.
- The script preflights candidate counts and rechecks modified dates before deletion, but it is **not transactional**. Files may change during a run; avoid concurrent tasks and folders with active writers.
- `MAX_DELETE_FILES` limits **file count**, not total bytes.
- It does not archive files, send notifications or delete the target directory.

For fuller deployment, incident diagnosis and acceptance testing, see `FileCleanup_Administrator_Guide.docx`.
