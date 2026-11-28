function Invoke-NarvikResetBackoffFile {
    # reset_backoff.txt clears failure backoff. An empty file resets every VM that is
    # currently in backoff; otherwise each non-blank line is a VM name to reset.
    $resetFile = Join-Path $script:RootPath 'reset_backoff.txt'
    if (-not (Test-Path -LiteralPath $resetFile -PathType Leaf)) {
        return
    }

    try {
        $names = @(Get-Content -LiteralPath $resetFile -ErrorAction Stop |
            ForEach-Object { ([string]$_).Trim() } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    catch {
        Write-NarvikLog -Level WARNING -Message "Could not read reset backoff control file '$resetFile': $($_.Exception.Message)"
        return
    }

    # Named VMs are checked against the eligible list, which only exists once the
    # vCenter inventory has been loaded; keep the file until then.
    if ($names.Count -gt 0 -and $null -eq $script:VCache) {
        Write-NarvikLog -Level DEBUG -Message 'Reset backoff control file contains VM names, but vCenter inventory is not loaded yet; it will be processed later.'
        return
    }

    $removed = 0
    if ($names.Count -eq 0) {
        $now = Get-Date
        $inBackoff = @($script:State.failed_attempts.Keys | Where-Object { Test-NarvikBackoffActive -VmName $_ -Now $now })
        foreach ($name in $inBackoff) {
            [void]$script:State.failed_attempts.Remove($name)
            $removed++
            Write-NarvikLog -Level INFO -Message "Backoff reset for VM '$name' by reset control file."
        }
    }
    else {
        $eligibleNames = @{}
        foreach ($vm in @($script:EligibleVMs)) {
            $eligibleNames[[string]$vm.Name] = $true
        }

        foreach ($name in $names) {
            if (-not $eligibleNames.ContainsKey($name)) {
                Write-NarvikLog -Level ERROR -Message "Reset backoff control file lists '$name', which is not an eligible VM; its backoff was not reset."
                continue
            }

            if ($script:State.failed_attempts.ContainsKey($name)) {
                [void]$script:State.failed_attempts.Remove($name)
                $removed++
                Write-NarvikLog -Level INFO -Message "Backoff reset for VM '$name' by reset control file."
            }
            else {
                Write-NarvikLog -Level INFO -Message "Reset control file lists VM '$name', which has no recorded backup failure; nothing to reset."
            }
        }
    }

    if ($removed -gt 0) {
        Save-NarvikState
    }

    try {
        Remove-Item -LiteralPath $resetFile -Force -ErrorAction Stop
    }
    catch {
        Write-NarvikLog -Level WARNING -Message "Could not remove reset backoff control file '$resetFile': $($_.Exception.Message)"
    }
}

function Invoke-NarvikControlFiles {
    $abortFile = Join-Path $script:RootPath 'abort.txt'
    $stopFile = Join-Path $script:RootPath 'stop.txt'

    if (Test-Path -LiteralPath $abortFile -PathType Leaf) {
        $script:AbortRequested = $true
        Write-NarvikLog -Level WARNING -Message "Abort control file detected; active backups will be terminated and Narvik will exit."
        try {
            Remove-Item -LiteralPath $abortFile -Force -ErrorAction Stop
        }
        catch {
            Write-NarvikLog -Level WARNING -Message "Could not remove abort control file '$abortFile': $($_.Exception.Message)"
        }
        Stop-NarvikActiveJobs -Force
        return
    }

    if (Test-Path -LiteralPath $stopFile -PathType Leaf) {
        if (-not $script:StopRequested) {
            $script:StopRequested = $true
            Write-NarvikLog -Level INFO -Message 'Stop control file detected; no new backups will be started. Waiting for active backups to finish.'
        }
        try {
            Remove-Item -LiteralPath $stopFile -Force -ErrorAction Stop
        }
        catch {
            Write-NarvikLog -Level WARNING -Message "Could not remove stop control file '$stopFile': $($_.Exception.Message)"
        }
    }

    Invoke-NarvikResetBackoffFile

    # suspend.txt is never deleted by Narvik; the operator removes it to resume.
    $suspendFile = Join-Path $script:RootPath 'suspend.txt'
    $suspendPresent = Test-Path -LiteralPath $suspendFile -PathType Leaf
    if ($suspendPresent -and -not $script:SuspendRequested) {
        $script:SuspendRequested = $true
        Write-NarvikLog -Level INFO -Message 'Suspend control file detected; no new backups (incremental or full) will be started while it exists. Active backups continue.'
    }
    elseif (-not $suspendPresent -and $script:SuspendRequested) {
        $script:SuspendRequested = $false
        Write-NarvikLog -Level INFO -Message 'Suspend control file removed; new backups may be started again.'
    }
}

function Invoke-NarvikMain {
    Write-NarvikLog -Level INFO -Message 'Main loop started.'

    while ($true) {
        Invoke-NarvikControlFiles
        if ($script:AbortRequested) {
            break
        }

        Update-NarvikRuntimeConfig

        $cacheAvailable = Update-NarvikVCenterCache
        if ($script:VCacheRefreshedThisLoop) {
            Update-NarvikEligibility -SendAlerts
            Write-NarvikVolumeFile
        }

        [void](Complete-NarvikJobs)
        Read-NarvikJobOutput

        # Runs before any backup is started in this cycle, so a baseline rollover
        # resets volume.txt and pending_count.txt before VMs become pending.
        Update-NarvikVolumeBaseline

        if ($script:StopRequested) {
            if ($script:ActiveJobs.Count -eq 0) {
                Write-NarvikLog -Level INFO -Message 'Stop request completed; no active backups remain.'
                break
            }

            Write-NarvikStats
            Start-Sleep -Seconds 10
            continue
        }

        if (-not $cacheAvailable -and $null -eq $script:VCache) {
            Write-NarvikLog -Level DEBUG -Message 'vCenter inventory is unavailable; backup scheduling is paused until the next collection attempt.'
        }
        else {
            $startedAny = $false
            if ($script:SuspendRequested) {
                $suspendedSelection = Select-NarvikNextBackup
                if ($null -ne $suspendedSelection) {
                    Write-NarvikLog -Level INFO -Message "Suspend control file present; $($suspendedSelection.Mode) backup for VM '$($suspendedSelection.VM.Name)' is allocable but was not started."
                }
            }
            elseif ($script:ActiveJobs.Count -ge $script:Config.max_backup_threads) {
                Write-NarvikLog -Level DEBUG -Message "Global backup limit reached ($($script:ActiveJobs.Count) of $($script:Config.max_backup_threads) active); no new backup will be started this cycle."
            }
            # At most one backup is started per cycle, so consecutive starts are
            # separated by the 10 second sleep at the end of the loop.
            if (-not $script:SuspendRequested -and $script:ActiveJobs.Count -lt $script:Config.max_backup_threads) {
                $selection = Select-NarvikNextBackup
                if ($null -ne $selection) {
                    $job = Start-NarvikBackupJob -Selection $selection
                    if ($null -ne $job) {
                        $startedAny = $true
                    }
                }
            }

            Update-NarvikPendingMonitoring
            Write-NarvikStats

            if (-not $startedAny -and $script:ActiveJobs.Count -eq 0) {
                Invoke-NarvikIdleMaintenance
            }
        }

        Start-Sleep -Seconds 10
    }

    if ($script:AbortRequested) {
        Write-NarvikLog -Level WARNING -Message 'Narvik was aborted by the operator.'
    }
    else {
        Write-NarvikLog -Level INFO -Message 'Narvik stopped normally.'
    }
}
