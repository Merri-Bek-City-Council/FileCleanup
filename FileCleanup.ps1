# FileCleanup.ps1 - Windows PowerShell 5.1+
# Arguments are KEY=VALUE pairs, quoted as one argument if they contain spaces.
param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Settings)
$ErrorActionPreference = 'Stop'
$script:logPath = $null
$script:mode = 'SUMMARY'
$script:started = Get-Date
$script:errors = 0
$script:deleted = 0
$script:bytesDeleted = [long]0
$script:examined = 0
$script:eligible = 0
$script:status = 'FAILED'
function Write-Log([string]$Text, [string]$Level='INFO', [bool]$Detail=$false) {
    if ($Detail -and $script:mode -ne 'DETAILED') { return }
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date),$Level,$Text
    Write-Host $line
    if ($script:logPath) { Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8 }
}
function Fail([string]$Message, [int]$Code=2) {
    Write-Log $Message 'ERROR'
    exit $Code
}
function FullPath([string]$Value) { return [IO.Path]::GetFullPath($Value).TrimEnd([char[]]@('\','/')) }
function IsWithin([string]$Path, [string]$Folder) {
    return $Path.Equals($Folder,[StringComparison]::OrdinalIgnoreCase) -or $Path.StartsWith($Folder + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)
}
function YesNo([string]$Value,[string]$Name) {
    if ($Value -notin @('Y','N')) { throw "$Name must be Y or N" }
    return ($Value -eq 'Y')
}
try {
    $defaults = @{
        TARGET_DIRECTORY=''; FILE_PATTERNS='*.*'; AGE=''; AGE_UNIT='DAYS'; RECURSIVE='N';
        DRY_RUN='Y'; LOG_MODE='SUMMARY'; LOG_DIRECTORY=(Join-Path $PSScriptRoot 'Logs');
        LOG_RETENTION_DAYS='90'; EXCLUDED_DIRECTORIES=''; MINIMUM_AGE_DAYS='0';
        MAX_DELETE_FILES='10000'; DELETE_EMPTY_FOLDERS='N'
    }
    foreach ($entry in $Settings) {
        if ($entry -notmatch '^([A-Za-z][A-Za-z0-9_]*)=(.*)$') { throw "Invalid argument '$entry'. Use KEY=VALUE (quote the entire argument if it contains spaces)." }
        $key=$Matches[1].ToUpperInvariant(); $value=$Matches[2]
        if (-not $defaults.ContainsKey($key)) { throw "Unknown parameter: $key" }
        $defaults[$key]=$value
    }
    $script:mode=$defaults.LOG_MODE.ToUpperInvariant()
    if ($script:mode -notin @('NONE','SUMMARY','DETAILED')) { throw 'LOG_MODE must be NONE, SUMMARY or DETAILED' }
    if ([string]::IsNullOrWhiteSpace($defaults.TARGET_DIRECTORY)) { throw 'TARGET_DIRECTORY is required' }
    if ($defaults.AGE -notmatch '^\d{1,6}$') { throw 'AGE must be a non-negative whole number' }
    $age=[int]$defaults.AGE
    $unit=$defaults.AGE_UNIT.ToUpperInvariant()
    if ($unit -notin @('DAYS','MONTHS')) { throw 'AGE_UNIT must be DAYS or MONTHS' }
    if ($defaults.LOG_RETENTION_DAYS -notmatch '^\d{1,6}$') { throw 'LOG_RETENTION_DAYS must be a non-negative integer' }
    if ($defaults.MINIMUM_AGE_DAYS -notmatch '^\d{1,6}$') { throw 'MINIMUM_AGE_DAYS must be a non-negative integer' }
    if ($defaults.MAX_DELETE_FILES -notmatch '^\d{1,9}$') { throw 'MAX_DELETE_FILES must be a non-negative integer' }
    $dry=YesNo $defaults.DRY_RUN.ToUpperInvariant() 'DRY_RUN'
    $recursive=YesNo $defaults.RECURSIVE.ToUpperInvariant() 'RECURSIVE'
    $empty=YesNo $defaults.DELETE_EMPTY_FOLDERS.ToUpperInvariant() 'DELETE_EMPTY_FOLDERS'
    $target=FullPath $defaults.TARGET_DIRECTORY
    if (-not (Test-Path -LiteralPath $target -PathType Container)) { throw "Target folder does not exist: $target" }
    $targetItem=Get-Item -LiteralPath $target -Force
    if (($targetItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Target cannot be a junction or symbolic link' }
    $root=[IO.Path]::GetPathRoot($target).TrimEnd([char[]]@('\','/'))
    if ($target.Equals($root,[StringComparison]::OrdinalIgnoreCase)) { throw 'Refusing to clean a drive or share root' }
    $patterns=@($defaults.FILE_PATTERNS.Split(';') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($patterns.Count -eq 0) { throw 'FILE_PATTERNS cannot be empty' }
    foreach ($pat in $patterns) {
        if ($pat -match '[\\/:]' -or $pat -match '\.\.' -or $pat -match '[\[\]]') { throw "Unsafe file pattern: $pat" }
    }
    $exclusions=New-Object 'System.Collections.Generic.List[string]'
    foreach ($ex in $defaults.EXCLUDED_DIRECTORIES.Split(';')) {
        if ([string]::IsNullOrWhiteSpace($ex)) { continue }
        $resolved=if ([IO.Path]::IsPathRooted($ex)) { FullPath $ex } else { FullPath (Join-Path $target $ex) }
        if (-not (IsWithin $resolved $target)) { throw "Excluded folder must be inside target: $ex" }
        $exclusions.Add($resolved)
    }
    if ($script:mode -ne 'NONE') {
        $logDir=FullPath $defaults.LOG_DIRECTORY
        if ($logDir.Equals($target,[StringComparison]::OrdinalIgnoreCase)) { throw 'LOG_DIRECTORY cannot equal TARGET_DIRECTORY' }
        [void](New-Item -ItemType Directory -Path $logDir -Force)
        if (IsWithin $logDir $target) { $exclusions.Add($logDir) }
        $script:logPath=Join-Path $logDir ('FileCleanup_{0:yyyyMMdd_HHmmss_fff}_{1}.log' -f (Get-Date),$PID)
        [void](New-Item -ItemType File -Path $script:logPath -ErrorAction Stop)
    }
    # Calendar-day comparison: the complete cutoff date is eligible.
    $now=Get-Date
    $cutoff=if ($unit -eq 'MONTHS') { $now.Date.AddMonths(-$age) } else { $now.Date.AddDays(-$age) }
    $minDays=[int]$defaults.MINIMUM_AGE_DAYS
    $minCutoff=$now.AddDays(-$minDays)
    $max=[int]$defaults.MAX_DELETE_FILES
    Write-Log "START target=$target patterns=$($patterns -join ';') age=$age $unit cutoff(inclusive)=$($cutoff.ToString('yyyy-MM-dd')) recursive=$recursive dryRun=$dry logMode=$script:mode minAgeDays=$minDays maxDeleteFiles=$max deleteEmptyFolders=$empty"
    Write-Log "Excluded directories: $($exclusions -join ';')"
    # Preflight enumerates before any deletion. Never traverse reparse-point folders.
    $files=New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
    $dirs=New-Object 'System.Collections.Generic.List[string]'
    $pending=New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($target)
    while ($pending.Count -gt 0) {
        $dir=$pending.Pop()
        if (@($exclusions | Where-Object { IsWithin $dir $_ }).Count -gt 0) { continue }
        $dirs.Add($dir)
        foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop)) {
            if ($item.PSIsContainer) {
                if ($recursive -and (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0)) { $pending.Push($item.FullName) }
            } else {
                $script:examined++
                if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                $match=$false
                foreach ($pattern in $patterns) {
                    if ($item.Name -like $pattern -or ($pattern -eq '*.*')) { $match=$true; break }
                }
                if (-not $match) { continue }
                if ($item.LastWriteTime.Date -gt $cutoff) { continue }
                if ($minDays -gt 0 -and $item.LastWriteTime -gt $minCutoff) { continue }
                $files.Add($item)
            }
        }
    }
    $script:eligible=$files.Count
    Write-Log "PREFLIGHT examined=$script:examined eligible=$script:eligible limit=$max"
    if ($files.Count -gt $max) { Fail "Safety limit exceeded: $($files.Count) eligible files > MAX_DELETE_FILES=$max. Nothing deleted." 3 }
    foreach ($file in $files) {
        if ($dry) {
            Write-Log "WOULD_DELETE path=$($file.FullName) modified=$($file.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) bytes=$($file.Length)" 'INFO' $true
        } else {
            try {
                # Do not follow reparse points or remove files modified since preflight.
                $current=Get-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                if (($current.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $current.LastWriteTime.Date -gt $cutoff -or ($minDays -gt 0 -and $current.LastWriteTime -gt $minCutoff)) {
                    Write-Log "SKIPPED changed file: $($file.FullName)" 'WARN'; continue
                }
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                $script:deleted++; $script:bytesDeleted += $current.Length
                Write-Log "DELETED path=$($file.FullName) modified=$($current.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')) bytes=$($current.Length)" 'INFO' $true
            } catch {
                $script:errors++
                Write-Log "DELETE_FAILED path=$($file.FullName) error=$($_.Exception.Message)" 'ERROR'
            }
        }
    }
    if ($empty -and -not $dry) {
        foreach ($dir in @($dirs | Sort-Object { $_.Length } -Descending)) {
            if ($dir -eq $target) { continue }
            try {
                if ((Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop | Select-Object -First 1) -eq $null) {
                    Remove-Item -LiteralPath $dir -ErrorAction Stop
                    Write-Log "REMOVED_EMPTY_FOLDER $dir" 'INFO' $true
                }
            } catch {
                $script:errors++
                Write-Log "EMPTY_FOLDER_FAILED path=$dir error=$($_.Exception.Message)" 'ERROR'
            }
        }
    }
    # Only rotate logs belonging to this utility; never remove current log.
    if ($script:logPath -and [int]$defaults.LOG_RETENTION_DAYS -gt 0) {
        $logCutoff=(Get-Date).AddDays(-[int]$defaults.LOG_RETENTION_DAYS)
        foreach ($old in @(Get-ChildItem -LiteralPath $logDir -Filter 'FileCleanup_*.log' -File -ErrorAction Stop)) {
            if ($old.FullName -ne $script:logPath -and $old.LastWriteTime -lt $logCutoff) {
                try { Remove-Item -LiteralPath $old.FullName -Force -ErrorAction Stop }
                catch { $script:errors++; Write-Log "LOG_RETENTION_FAILED path=$($old.FullName) error=$($_.Exception.Message)" 'ERROR' }
            }
        }
    }
    $script:status=if ($script:errors -eq 0) { if ($dry) { 'DRY_RUN_OK' } else { 'SUCCESS' } } else { 'PARTIAL_FAILURE' }
    $elapsed=[math]::Round(((Get-Date)-$script:started).TotalSeconds,2)
    Write-Log "SUMMARY status=$script:status examined=$script:examined eligible=$script:eligible deleted=$script:deleted deletedBytes=$script:bytesDeleted errors=$script:errors durationSeconds=$elapsed"
    if ($script:errors -gt 0) { exit 4 }
    exit 0
} catch {
    Write-Log "FAILED $($_.Exception.Message)" 'ERROR'
    exit 2
}
