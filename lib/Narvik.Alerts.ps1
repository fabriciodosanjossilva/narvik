function Send-NarvikDuplicateNameAlerts {
    if ($null -eq $script:DuplicateNameCases -or @($script:DuplicateNameCases).Count -eq 0) {
        return
    }

    if (-not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; duplicate VM name alert skipped.'
        return
    }

    $now = Get-Date
    $dueCases = [System.Collections.Generic.List[object]]::new()

    foreach ($case in @($script:DuplicateNameCases)) {
        $key = ([string]$case.Name).ToLowerInvariant()
        $lastAlert = $null
        if ($script:State.duplicate_name_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.duplicate_name_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "Duplicate VM name '$($case.Name)' was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueCases.Add($case)
    }

    if ($dueCases.Count -eq 0) {
        return
    }

    $body = New-Object System.Text.StringBuilder
    [void]$body.AppendLine('Narvik detected multiple eligible VMs with the same name.')
    [void]$body.AppendLine('This is not supported by the backup command and must be resolved.')
    [void]$body.AppendLine('')
    [void]$body.AppendLine('The following VMs were excluded from backup:')
    [void]$body.AppendLine('')

    foreach ($case in $dueCases) {
        [void]$body.AppendLine("Name: '$($case.Name)'")
        foreach ($vm in @($case.VMs)) {
            [void]$body.AppendLine("  - Folder: '$($vm.FolderPath)' | Host: '$($vm.HostName)' | MoRef: '$($vm.MoRef)'")
        }
        [void]$body.AppendLine('')
    }

    $subject = '[Narvik] Duplicate VM names detected - action required'
    $sent = Send-NarvikMail -Subject $subject -Body $body.ToString()

    if ($sent) {
        foreach ($case in $dueCases) {
            $key = ([string]$case.Name).ToLowerInvariant()
            $script:State.duplicate_name_alerts[$key] = $now
        }
        Save-NarvikState
        Write-NarvikLog -Level INFO -Message "Duplicate VM name alert sent for $($dueCases.Count) name(s)."
    }
    else {
        Write-NarvikLog -Level ERROR -Message 'Duplicate VM name alert could not be sent; it will be retried on the next inventory collection.'
    }
}

function Send-NarvikInventoryRuleAlerts {
    $nameCases = @($script:UnsupportedNameCases)
    $clusterCases = @($script:DatastoreClusterCases)
    $managementClassCases = @($script:ManagementClassCases)
    if ($nameCases.Count -eq 0 -and $clusterCases.Count -eq 0 -and $managementClassCases.Count -eq 0) {
        return
    }

    if (-not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; inventory rule alert skipped.'
        return
    }

    $now = Get-Date
    $dueNameCases = [System.Collections.Generic.List[object]]::new()
    $dueClusterCases = [System.Collections.Generic.List[object]]::new()
    $dueManagementClassCases = [System.Collections.Generic.List[object]]::new()

    foreach ($vm in $nameCases) {
        $key = ([string]$vm.Name).ToLowerInvariant()
        $lastAlert = $null
        if ($script:State.inventory_rule_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.inventory_rule_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "VM '$($vm.Name)' with an unsupported name was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueNameCases.Add($vm)
    }

    foreach ($case in $clusterCases) {
        $vm = $case.VM
        $key = ([string]$vm.Name).ToLowerInvariant()
        $lastAlert = $null
        if ($script:State.inventory_rule_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.inventory_rule_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "VM '$($vm.Name)' with an invalid datastore cluster association was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueClusterCases.Add($case)
    }

    foreach ($case in $managementClassCases) {
        $vm = $case.VM
        $key = ([string]$vm.Name).ToLowerInvariant()
        $lastAlert = $null
        if ($script:State.inventory_rule_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.inventory_rule_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "VM '$($vm.Name)' with an unmapped datastore cluster was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueManagementClassCases.Add($case)
    }

    if ($dueNameCases.Count -eq 0 -and $dueClusterCases.Count -eq 0 -and $dueManagementClassCases.Count -eq 0) {
        return
    }

    $body = New-Object System.Text.StringBuilder
    [void]$body.AppendLine('Narvik detected VMs that cannot be backed up because of their name, datastore cluster association or missing management class mapping.')
    [void]$body.AppendLine('The following VMs were excluded from backup:')
    [void]$body.AppendLine('')

    if ($dueNameCases.Count -gt 0) {
        [void]$body.AppendLine('VMs with names not supported by the backup command:')
        [void]$body.AppendLine('')
        foreach ($vm in $dueNameCases) {
            [void]$body.AppendLine("Name: '$($vm.Name)'")
            [void]$body.AppendLine("  - Folder: '$($vm.FolderPath)' | Host: '$($vm.HostName)' | MoRef: '$($vm.MoRef)'")
            [void]$body.AppendLine('')
        }
    }

    if ($dueClusterCases.Count -gt 0) {
        [void]$body.AppendLine('VMs not associated with exactly one datastore cluster:')
        [void]$body.AppendLine('')
        foreach ($case in $dueClusterCases) {
            $vm = $case.VM
            $clusters = @($case.DatastoreClusters)
            $clusterText = 'none'
            if ($clusters.Count -gt 0) {
                $clusterText = "'" + ($clusters -join "', '") + "'"
            }
            [void]$body.AppendLine("Name: '$($vm.Name)'")
            [void]$body.AppendLine("  - Folder: '$($vm.FolderPath)' | Host: '$($vm.HostName)' | MoRef: '$($vm.MoRef)'")
            [void]$body.AppendLine("  - Datastore clusters: $clusterText")
            $standaloneNames = @()
            if ($case.PSObject.Properties.Name -contains 'StandaloneDatastores') {
                $standaloneNames = @($case.StandaloneDatastores)
            }
            if ($standaloneNames.Count -gt 0) {
                [void]$body.AppendLine("  - Datastores outside a datastore cluster: '" + ($standaloneNames -join "', '") + "'")
            }
            [void]$body.AppendLine('')
        }
    }

    if ($dueManagementClassCases.Count -gt 0) {
        [void]$body.AppendLine('VMs whose datastore cluster has no management class mapping:')
        [void]$body.AppendLine('')
        foreach ($case in $dueManagementClassCases) {
            $vm = $case.VM
            [void]$body.AppendLine("Name: '$($vm.Name)'")
            [void]$body.AppendLine("  - Folder: '$($vm.FolderPath)' | Host: '$($vm.HostName)' | MoRef: '$($vm.MoRef)'")
            [void]$body.AppendLine("  - Datastore cluster: '$($case.DatastoreCluster)'")
            [void]$body.AppendLine('')
        }
    }

    $subject = '[Narvik] VMs with unsupported names, datastore cluster associations or management class mappings - action required'
    $sent = Send-NarvikMail -Subject $subject -Body $body.ToString()

    if ($sent) {
        $reportedKeys = @{}
        foreach ($vm in $dueNameCases) {
            $key = ([string]$vm.Name).ToLowerInvariant()
            $script:State.inventory_rule_alerts[$key] = $now
            $reportedKeys[$key] = $true
        }
        foreach ($case in $dueClusterCases) {
            $key = ([string]$case.VM.Name).ToLowerInvariant()
            $script:State.inventory_rule_alerts[$key] = $now
            $reportedKeys[$key] = $true
        }
        foreach ($case in $dueManagementClassCases) {
            $key = ([string]$case.VM.Name).ToLowerInvariant()
            $script:State.inventory_rule_alerts[$key] = $now
            $reportedKeys[$key] = $true
        }
        Save-NarvikState
        Write-NarvikLog -Level INFO -Message "Unsupported name/datastore cluster/management class alert sent for $($reportedKeys.Count) VM(s)."
    }
    else {
        Write-NarvikLog -Level ERROR -Message 'Unsupported name/datastore cluster/management class alert could not be sent; it will be retried on the next inventory collection.'
    }
}

function Send-NarvikDiskSizeAlerts {
    $cases = @($script:DiskSizeCases)
    if ($cases.Count -eq 0) {
        return
    }

    if (-not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; disk size alert skipped.'
        return
    }

    $now = Get-Date
    $dueCases = [System.Collections.Generic.List[object]]::new()

    foreach ($case in $cases) {
        $key = ([string]$case.VM.Name).ToLowerInvariant()
        $lastAlert = $null
        if ($script:State.disk_size_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.disk_size_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "VM '$($case.VM.Name)' with a disk size that is not a multiple of 1 MiB was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueCases.Add($case)
    }

    if ($dueCases.Count -eq 0) {
        return
    }

    $body = New-Object System.Text.StringBuilder
    [void]$body.AppendLine('Narvik detected VMs with disks whose size is not a multiple of 1 MiB.')
    [void]$body.AppendLine('The backup command requires disk sizes that are a multiple of 1 MiB.')
    [void]$body.AppendLine('')
    [void]$body.AppendLine('The following VMs were excluded from backup:')
    [void]$body.AppendLine('')

    foreach ($case in $dueCases) {
        $vm = $case.VM
        [void]$body.AppendLine("Name: '$($vm.Name)'")
        [void]$body.AppendLine("  - Folder: '$($vm.FolderPath)' | Host: '$($vm.HostName)' | MoRef: '$($vm.MoRef)'")
        foreach ($disk in @($case.Disks)) {
            $capacityKb = 0L
            if ($disk.PSObject.Properties.Name -contains 'CapacityInKB') {
                $capacityKb = [long]$disk.CapacityInKB
            }
            $roundedKb = Get-NarvikDiskRoundedCapacityKB -CapacityInKB $capacityKb
            [void]$body.AppendLine("  - Disk: '$($disk.Label)' | Size: $capacityKb KiB | Corrected size: $roundedKb KiB")
            [void]$body.AppendLine("    To fix, run manually: $(Get-NarvikDiskFixCommand -VMName $vm.Name -DiskName $disk.Label -CapacityInKB $roundedKb)")
        }
        [void]$body.AppendLine('')
    }

    $subject = '[Narvik] VM disks whose size is not a multiple of 1 MiB - action required'
    $sent = Send-NarvikMail -Subject $subject -Body $body.ToString()

    if ($sent) {
        foreach ($case in $dueCases) {
            $key = ([string]$case.VM.Name).ToLowerInvariant()
            $script:State.disk_size_alerts[$key] = $now
        }
        Save-NarvikState
        Write-NarvikLog -Level INFO -Message "Disk size alert sent for $($dueCases.Count) VM(s)."
    }
    else {
        Write-NarvikLog -Level ERROR -Message 'Disk size alert could not be sent; it will be retried on the next inventory collection.'
    }
}

function Send-NarvikPriorityClusterAlerts {
    $unknownEntries = @()
    if ($null -ne $script:VCache -and $script:VCache.PSObject.Properties.Name -contains 'UnknownPriorityEntries') {
        $unknownEntries = @($script:VCache.UnknownPriorityEntries)
    }

    if ($unknownEntries.Count -eq 0) {
        return
    }

    if (-not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; backup priority name alert skipped.'
        return
    }

    $now = Get-Date
    $dueEntries = New-Object 'System.Collections.Generic.List[object]'

    foreach ($entry in $unknownEntries) {
        $key = ''
        if ($null -ne $entry.PSObject.Properties['Key']) {
            $key = [string]$entry.Key
        }
        if ([string]::IsNullOrWhiteSpace($key)) {
            continue
        }

        $lastAlert = $null
        if ($script:State.priority_cluster_alerts.ContainsKey($key)) {
            $lastAlert = $script:State.priority_cluster_alerts[$key]
        }

        if ($null -ne $lastAlert) {
            $ageHours = ($now - $lastAlert).TotalHours
            if ($ageHours -lt 24) {
                Write-NarvikLog -Level INFO -Message "Backup priority entry '$key' was already reported at $($lastAlert.ToString('yyyy-MM-dd HH:mm:ss')); alert suppressed for 24 hours."
                continue
            }
        }

        [void]$dueEntries.Add($entry)
    }

    if ($dueEntries.Count -eq 0) {
        return
    }

    $body = New-Object System.Text.StringBuilder
    [void]$body.AppendLine('Narvik did not find the following names from the backup priority configuration in vCenter.')
    [void]$body.AppendLine('Their priority and max_threads settings are not being applied to any VM.')
    [void]$body.AppendLine('Fix the names in config.json or remove the entries.')
    [void]$body.AppendLine('')
    foreach ($entry in $dueEntries) {
        [void]$body.AppendLine('- ' + [string]$entry.Message)
    }

    $subject = '[Narvik] Names in the backup priority configuration not found in vCenter - action required'
    $sent = Send-NarvikMail -Subject $subject -Body $body.ToString()

    if ($sent) {
        foreach ($entry in $dueEntries) {
            $script:State.priority_cluster_alerts[[string]$entry.Key] = $now
        }
        Save-NarvikState
        Write-NarvikLog -Level INFO -Message "Backup priority name alert sent for $($dueEntries.Count) entr(y/ies)."
    }
    else {
        Write-NarvikLog -Level ERROR -Message 'Backup priority name alert could not be sent; it will be retried on the next inventory collection.'
    }
}

function Update-NarvikIndependentDiskControl {
    param(
        [switch]$SendAlerts
    )

    if ($null -eq $script:VCache) {
        return
    }

    $allDiskKeys = @{}
    $allDisksByKey = @{}

    foreach ($vm in @($script:VCache.VMs)) {
        foreach ($disk in @($vm.Disks)) {
            if (-not $disk.Independent) {
                continue
            }
            $key = "$($vm.Name)|$($disk.Label)"
            $allDiskKeys[$key] = $true
            $allDisksByKey[$key] = [pscustomobject]@{
                VM   = $vm
                Disk = $disk
            }
        }
    }

    $existingKeys = @{}
    foreach ($entry in @($script:IndependentDisks)) {
        $existingKeys["$($entry.vm)|$($entry.disk)"] = $true
    }

    $kept = @()
    $changed = $false
    foreach ($entry in @($script:IndependentDisks)) {
        $key = "$($entry.vm)|$($entry.disk)"
        if ($allDiskKeys.ContainsKey($key)) {
            $kept += $entry
        }
        else {
            $changed = $true
            Write-NarvikLog -Level INFO -Message "Removed stale independent disk control entry for VM '$($entry.vm)', disk '$($entry.disk)'."
        }
    }
    $script:IndependentDisks = @($kept)

    if ($SendAlerts -and -not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; independent disk alert skipped.'
    }

    if ($SendAlerts -and (Test-NarvikMailEnabled)) {
        $now = Get-Date
        # Key -> declaration position of the disk within its VM (order as listed by vCenter).
        $eligibleKeys = @{}
        foreach ($vm in @($script:EligibleVMs)) {
            $diskList = @($vm.Disks)
            for ($i = 0; $i -lt $diskList.Count; $i++) {
                if ($diskList[$i].Independent) {
                    $eligibleKeys["$($vm.Name)|$($diskList[$i].Label)"] = $i
                }
            }
        }

        # Collect every newly found independent disk of this inventory pass, then send them in one message.
        $newCases = [System.Collections.Generic.List[object]]::new()
        foreach ($key in $eligibleKeys.Keys) {
            if ($existingKeys.ContainsKey($key)) {
                continue
            }

            $item = $allDisksByKey[$key]
            if ($null -eq $item) {
                continue
            }

            $vm = $item.VM
            $disk = $item.Disk
            Write-NarvikLog -Level WARNING -Message "Independent disk detected on VM '$($vm.Name)': '$($disk.Label)', $($disk.SizeGB) GB, datastore '$($disk.Datastore)'."
            [void]$newCases.Add([pscustomobject]@{
                VM       = $vm
                Disk     = $disk
                Position = [int]$eligibleKeys[$key]
            })
        }

        if ($newCases.Count -gt 0) {
            # E-mail order: VM name, then disk declaration order within the VM.
            $sortedCases = @($newCases | Sort-Object -Property @{ Expression = { [string]$_.VM.Name } }, @{ Expression = { $_.Position } })
            $vmGroups = @($sortedCases | Group-Object -Property { [string]$_.VM.Name })

            $body = New-Object System.Text.StringBuilder
            [void]$body.AppendLine('Narvik detected independent disks on eligible VMs.')
            [void]$body.AppendLine('Independent disks may not be handled correctly by snapshot backups.')
            [void]$body.AppendLine('')

            foreach ($group in $vmGroups) {
                $vm = $group.Group[0].VM
                [void]$body.AppendLine("VM: '$($vm.Name)'")
                [void]$body.AppendLine("Folder: '$($vm.FolderPath)'")
                [void]$body.AppendLine("Host: '$($vm.HostName)'")
                foreach ($item in $group.Group) {
                    $disk = $item.Disk
                    [void]$body.AppendLine("  - Disk: '$($disk.Label)' | Type: '$($disk.Type)' | Size: $($disk.SizeGB) GB | Datastore: '$($disk.Datastore)' | Datastore cluster: '$($disk.DatastoreCluster)'")
                }
                [void]$body.AppendLine('')
            }

            $subject = "[Narvik] Independent disks detected on $($vmGroups.Count) VM(s)"
            $sent = Send-NarvikMail -Subject $subject -Body $body.ToString()
            if ($sent) {
                foreach ($item in $newCases) {
                    $script:IndependentDisks += [pscustomobject]@{
                        vm         = [string]$item.VM.Name
                        disk       = [string]$item.Disk.Label
                        first_seen = $now.ToString('o')
                    }
                    $existingKeys["$($item.VM.Name)|$($item.Disk.Label)"] = $true
                }
                $changed = $true
                Write-NarvikLog -Level INFO -Message "Independent disk alert sent for $($newCases.Count) disk(s) on $($vmGroups.Count) VM(s)."
            }
            else {
                Write-NarvikLog -Level ERROR -Message 'Independent disk alert could not be sent; it will be retried on the next inventory collection.'
            }
        }
    }

    if ($changed) {
        Save-NarvikIndependentDisks
    }
}

function Update-NarvikForeignDatastoreControl {
    param(
        [switch]$SendAlerts
    )

    if ($null -eq $script:VCache) {
        return
    }

    # Current cases, keyed by VM, reference kind and file.
    $current = @{}
    foreach ($case in @($script:VCache.ForeignDatastoreCases)) {
        $current["$($case.VM)|$($case.Kind)|$($case.File)"] = $case
    }

    $changed = $false
    $kept = @()
    # Sorted by VM so the log lines of one VM are consecutive.
    foreach ($entry in @($script:ForeignDatastoreAlerts | Sort-Object -Property vm, kind, file)) {
        $key = "$($entry.vm)|$($entry.kind)|$($entry.file)"
        if ($current.ContainsKey($key)) {
            $kept += $entry
        }
        else {
            $changed = $true
            Write-NarvikLog -Level INFO -Message "Foreign datastore case resolved: VM '$($entry.vm)', $($entry.kind), '$($entry.file)'."
        }
    }
    $script:ForeignDatastoreAlerts = @($kept)

    if ($SendAlerts -and $current.Count -gt 0 -and -not (Test-NarvikMailEnabled)) {
        Write-NarvikLog -Level DEBUG -Message 'SMTP server is not configured; foreign datastore alert skipped.'
    }
    # Recipients are multiple_datastore_mail_to, not mail_to. Without recipients the case
    # is not recorded as sent, so the alert goes out once the list is filled in.
    $recipients = @($script:Config.multiple_datastore_mail_to)
    if ($SendAlerts -and $current.Count -gt 0 -and (Test-NarvikMailEnabled) -and $recipients.Count -eq 0) {
        Write-NarvikLog -Level WARNING -Message 'Powered-on VM multiple datastore alert not sent: multiple_datastore_mail_to is empty.'
    }
    if ($SendAlerts -and $current.Count -gt 0 -and (Test-NarvikMailEnabled) -and $recipients.Count -gt 0) {
        $now = Get-Date
        $entries = @{}
        foreach ($entry in $script:ForeignDatastoreAlerts) {
            $entries["$($entry.vm)|$($entry.kind)|$($entry.file)"] = $entry
        }

        # Send when a case is new, or when an open case was last emailed 24 hours ago or more.
        $due = $false
        $newKeys = @()
        foreach ($key in $current.Keys) {
            if (-not $entries.ContainsKey($key)) {
                $due = $true
                $newKeys += $key
                continue
            }
            $lastSent = $entries[$key].last_sent
            if ([string]::IsNullOrWhiteSpace([string]$lastSent) -or ($now - [datetime]$lastSent).TotalHours -ge 24) {
                $due = $true
            }
        }

        if ($due) {
            $cases = @($current.Values | Sort-Object -Property VM, Kind, File)
            # Iterate the sorted case list (not the hashtable keys) so that all new cases of
            # one VM are logged on consecutive lines.
            foreach ($case in $cases) {
                if ($newKeys -notcontains "$($case.VM)|$($case.Kind)|$($case.File)") {
                    continue
                }
                Write-NarvikLog -Level WARNING -Message "Powered-on VM '$($case.VM)' references VMFS datastore '$($case.Datastore)' through $($case.Kind): '$($case.File)' (home datastore '$($case.HomeDatastore)')."
            }

            $body = New-Object System.Text.StringBuilder
            [void]$body.AppendLine('Narvik found powered-on VMs that reference a VMFS datastore other than the one holding their .vmx file.')
            [void]$body.AppendLine('A VM that depends on more than one datastore cannot be powered on after a storage snapshot restore without manual changes.')
            [void]$body.AppendLine('')
            [void]$body.AppendLine("Open cases: $($cases.Count)")
            foreach ($case in $cases) {
                [void]$body.AppendLine('')
                [void]$body.AppendLine("VM: '$($case.VM)'")
                [void]$body.AppendLine("Home datastore (.vmx): '$($case.HomeDatastore)'")
                [void]$body.AppendLine("Reference: $($case.Kind)")
                [void]$body.AppendLine("File: '$($case.File)'")
                [void]$body.AppendLine("VMFS datastore: '$($case.Datastore)'")
            }

            $sent = Send-NarvikMail -Subject '[Narvik] Powered-on VM depends on more than one VMFS datastore' -Body $body.ToString() -To $recipients
            if ($sent) {
                $stamp = $now.ToString('o')
                foreach ($key in $current.Keys) {
                    if ($entries.ContainsKey($key)) {
                        $entries[$key].last_sent = $stamp
                    }
                    else {
                        $case = $current[$key]
                        $script:ForeignDatastoreAlerts += [pscustomobject]@{
                            vm         = [string]$case.VM
                            kind       = [string]$case.Kind
                            file       = [string]$case.File
                            first_seen = $stamp
                            last_sent  = $stamp
                        }
                    }
                }
                $changed = $true
            }
            else {
                Write-NarvikLog -Level ERROR -Message 'Foreign datastore alert could not be sent; it will be retried on the next inventory collection.'
            }
        }
    }

    if ($changed) {
        Save-NarvikForeignDatastoreAlerts
    }
}
