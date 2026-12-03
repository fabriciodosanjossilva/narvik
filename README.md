# Narvik

Narvik is a backup coordinator for IBM Storage Protect for VMware. It runs on Windows
Server, reads the VMware inventory from vCenter, decides which virtual machines are due
for a backup, and starts `dsmc` backup processes for them, in parallel, while monitoring
their results.

Narvik does not store backup data and does not change anything in vCenter.

## Features

### Scheduling

- **Incremental backups.** A VM is due for an incremental backup when its last successful
  incremental is older than the nightly baseline set by `incremental_baseline_time`.
  The last backup time is read from the `<Last Backup (IBM Spectrum Protect)>` block that
  `dsmc` writes to the VM notes.
- **Full backups.** A full backup (`Incremental Forever - Full`) is scheduled when the last
  full is older than `full_backup_max_age_days`. Full backups run only inside a window
  defined per day of the week:
  - `full_backup_unrestricted_days`: full backups allowed all day.
  - `full_backup_limited_days`: full backups allowed only before `full_backup_limited_until`.
  - Days in neither list never receive a full backup.
  Oldest full backups run first. Incremental backups always have priority over full backups.
  If `full_backup_max_age_days` is not set, no automatic full backup is scheduled.

- **Opt-out by vSphere tag.** A configurable tag (for example `NAO_FAZER_BACKUP_POR_SNAPSHOT`)
  excludes a VM when it is set on the VM, its cluster, its resource pool, its host, its VM
  folder, or a VMFS datastore or datastore cluster used by its disks. Tags on ancestor
  folders do not apply.

### Eligibility rules

Narvik checks each VM before scheduling it. A VM that fails a rule is not backed up and is
reported by email.

- RDM disks.
- VM names not supported by the backup command.
- Duplicate VM names.
- Disks whose size is not a multiple of 1 MiB. The alert lists each disk with its current size,
  the corrected size in KiB (rounded up to the next multiple of 1 MiB) and the
  `Set-HardDisk -capacityKB` command to resize it.
- Disks on datastores that are not VMFS.
- Disks that are outside every datastore cluster, or that span more than one datastore
  cluster, so no single management class can be chosen.
- No datastore cluster with a management class mapping for the VM.

Other handling:

- **Independent disks** do not exclude a VM. The VM is backed up and an alert is sent to
  `mail_to` and to the optional `mail_to_additional_on_independent_disk` addresses, because
  snapshots may not capture those disks consistently. Each inventory collection sends one
  message that lists all newly found independent disks.
- **ISO images** attached to CD/DVD drives are ignored.
- **VMware Live Site Recovery placeholder VMs** are skipped without an alert.
- **Tag exclusion is checked first.** A VM excluded by tag is not reported for any other rule.

### Management class

- Each datastore cluster is mapped to an IBM Storage
  Protect management class in `datastore_cluster_to_management_class`. The management class
  of a VM is the one mapped to the datastore cluster that holds its disks. A VM is eligible only when all
  its disks are in one datastore cluster and that cluster has a mapping. A VM whose disks span
  several datastore clusters, or include a datastore outside every cluster, is not eligible,
  and a datastore cluster without a mapping makes its VMs ineligible too. Both cases are
  reported by email.

### Concurrency and queue

- **Global limit.** At most `max_backup_threads` `dsmc` processes run at the same time.
- **Gradual start.** At most one new backup is started per control cycle (about 10 seconds).
- **One backup per ESXi host.** By default, no two backups run on the same host at the same time.
- **Fallback on shared hosts.** When no other VM can start, a VM on a host that is already
  running a backup may start, up to 4 concurrent backups per host in total.
- **Cluster priority.** `priority_clusters` gives a cluster a positive or negative priority.
- **Resource pool priority.** `priority_resource_pools` gives a resource pool inside a named
  cluster the same kind of priority.
- **Queue order.** Eligible VMs are ordered by cluster priority, then resource pool priority,
  then VM folder path. Priorities only change
  the order of VMs that are waiting. Full backups are ordered by cluster priority, then resource
  pool priority, then oldest last full backup, then smallest VM size.
- **Per-cluster limit.** `cluster_max_threads` sets the maximum number of concurrent backups
  in each cluster.

### Retry and error handling

- **Duplicate GUID recovery.** When `dsmc` reports `ANS1715E`, the VM is retried with
  `-VMBACKUPUPDATEGUID` and `-mode=IFFull`. The full backup forced by this rule runs
  regardless of `full_backup_max_age_days`.
- **Failure backoff.** After a failed backup, the VM waits `backup_error_backoff_base_minutes`
  (default 1). Each further consecutive failure multiplies the wait by
  `backup_error_backoff_factor` (default 4), up to `backup_error_backoff_max_minutes`
  (default 720). The wait never extends past the next occurrence of `incremental_baseline_time`,
  so the VM is eligible for a retry when the baseline rolls over.
  The count resets after a successful backup.
- **Success check.** A backup is successful only when `dsmc` exits with code 0 and reports
  backed-up objects in its output.
- **dsmc error scanning.** Lines containing an `ANS<digits>E` code are logged as warnings.
  When a backup fails, lines containing `ANS<digits>[EW]` are logged at INFO and the full
  output is logged at DEBUG.
- **vCenter inventory cache.** The inventory is cached for one hour. A failed read is retried
  after one minute.

### Alerts by email

Each email lists the affected objects. Unless stated otherwise, the same object is not
emailed again for 24 hours.

- **Duplicate VM names.** Emailed when eligible VMs share a name. Duplicate names are
  excluded from backup.
- **Unsupported VM names.** Emailed for VMs whose name the backup command does not support.
- **Datastore cluster association.** Emailed for VMs that are not associated with exactly one
  datastore cluster, including a disk on a datastore outside every datastore cluster, and for
  VMs whose datastore cluster has no entry in `datastore_cluster_to_management_class`.
- **Disk size.** Emailed for disks whose size is not a multiple of 1 MiB, with the corrected
  size and the `Set-HardDisk -capacityKB` command.
- **Independent disks.** Emailed for independent disks on eligible VMs, sent to `mail_to`
  and to `mail_to_additional_on_independent_disk`. One message lists all newly found
  independent disks from the same inventory collection.
- **Powered-on VMs with more than one VMFS datastore.** Emailed for each powered-on VM that
  references a VMFS datastore other than the one holding its `.vmx` file. The references
  checked are virtual disks (including the RDM mapping file), CD/DVD ISO images, floppy
  images, and VM files such as swap, snapshot, suspend, log and NVRAM files. Datastores of
  other types are not checked. The check covers every powered-on VM, whether or not it is
  eligible for backup. The email lists all open cases to `mail_to`. While a case stays open,
  the email is sent again after 24 hours.
- **Critical dsmc errors.** `ANS1030E`, `ANS1706E`, `ANS4169E` and `ANS4200E` are emailed with
  the timestamp and the VM being backed up.
- **Fatal errors.** Emailed with the exit code and the full log attached.

### Monitoring and reports

- **Queue files.** `eligible_count.txt`, `eligible_vms.txt` and `pending_count.txt` are written
  for external tools.
- **Transferred volume.** Each successful backup records the bytes sent. After each successful backup, `volume.txt` is rewritten with the
  total for the eligible VMs whose last backup is at or after the incremental baseline. Each
  eligible VM also has `monitoring/vm/<name>/volume.txt`.
- **Logs.** One log per VM backup under `log/vm/`, and a daily-rotated main log under `log/narvik/`.
  Set `debug` to `true` for verbose logs.
- **Idle maintenance report.** When no backup is running or started in a cycle, Narvik writes
  the eligible and non-eligible VM lists to the log and emails a report, at most once every
  20 hours. The report has a summary (counts of eligible, non-eligible, pending and in-backoff
  VMs; transmitted volume since the incremental baseline; volume of the last backup of all
  eligible VMs; number and percentage of eligible VMs whose last full backup is within
  `full_backup_max_age_days`) and listings sorted by name, with each VM's size, for the eligible,
  pending and in-backoff VMs. The listings end with the eligible VMs sorted by the size of their
  last backup, largest first, shown as size in GB and then name. It is sent to `mail_to` when an
  SMTP server is configured.

### Operation

- **Read-only towards vCenter.** Narvik reads inventory and tags. It does not create, change or
  delete objects in vCenter.
- **Preview mode.** `dsmc_use_preview: true` passes `-preview` to `dsmc`,
  so nothing is backed up.
- **Live configuration reload.** `config.json` is re-read every cycle.
- **Single instance.** A second copy using the same root folder is refused.
- **Credentials in files.** The vCenter password and SMTP password are read from specific files in the
  root folder.
- **Control files.** Files placed in the root folder control the running daemon:

  | File | Effect |
  |---|---|
  | `stop.txt` | Finish active backups, then exit. Deleted by Narvik once read. |
  | `abort.txt` | Kill active backups and exit. Deleted by Narvik once read. |
  | `suspend.txt` | Do not start new backups; active ones continue. Not deleted by Narvik; remove it to resume. |
  | `reset_backoff.txt` | Empty: reset backoff for all VMs in backoff. Otherwise: reset backoff for each VM name listed, one per line. Deleted once processed. |

## Requirements

- Windows Server 2019 with Windows PowerShell 5.1 or later.
- VMware PowerCLI (`VMware.VimAutomation.Core`).
- IBM Storage Protect client for VMware (`dsmc.exe`).
- A vCenter account with read access to inventory and tags.
- An SMTP server, for alerts (optional).

## Setup

1. Copy the whole folder to the server. The `lib` folder must stay next to `Narvik.ps1`.
2. Create the root folder. Narvik does not create it. Copy `config.example.json` into it as
   `config.json` and fill in the settings. Create the password files it refers to.
3. Run `Narvik.ps1 <root-folder>`. Narvik creates its `log`, `control` and `monitoring`
   folders as needed.

## Scope

- Narvik drives `dsmc`. It does not manage IBM Storage Protect server policies, retention or
  storage capacity.
- Backups are VM snapshot backups, as performed by `dsmc backup vm`.
