# Description

Narvik is a backup automation for "IBM Storage Protect for VMWare" on Windows Server.

## Features

- Unattended daemon: runs continuously, no external scheduler needed.
  Stopping is graceful: `stop.txt` lets active backups finish, `abort.txt`
  kills them and exits immediately. `suspend.txt` pauses the start of new
  backups (incremental and full) while active ones keep running; Narvik does
  not delete it, the operator removes it to resume. While it exists and a VM
  is allocable, each main-loop cycle logs an INFO line. `reset_backoff.txt`
  clears failure backoff: if empty, every VM currently in backoff is reset;
  otherwise each non-blank line is a VM name whose backoff is reset (names that
  are not eligible VMs are logged as errors). Narvik deletes the file once
  processed.
- Automatic inventory: reads VMs, templates, hosts, datastore clusters, VM
  folders, datacenters, datastores and hard disks, using only VMFS datastores;
  other datastore types and non-VM folders are ignored. VM folder paths include
  the datacenter. When the opt-out rule is
  configured, it also reads the assignments of that single tag per entity type
  (VM and template, VMFS datastore, datastore cluster, VM folder, host, cluster
  and resource pool); caches the result for an hour and retries a failed
  collection after a minute, so a flaky vCenter never halts backups for long.
  The cache is refreshed as soon as the configured tag
  changes, so enabling or changing the opt-out rule does not wait for it to
  expire. Narvik only reads from vCenter: it never creates, reconfigures or
  deletes anything there.
- Policy by placement: each datastore cluster maps to an IBM Storage
  Protect management class, so the backup policy follows where the VM lives.
- Incremental backups: backs up any eligible VM whose last incremental
  backup, read from the `<Last Backup (IBM Spectrum Protect)>` block that
  `dsmc` writes to the VM Notes, is older than the nightly baseline. The baseline
  time is set by `incremental_baseline_time` (`HH:mm` local time, `00:00` to `23:59`,
  required); before that time of day the baseline is the previous day's occurrence.
  The block must contain `Status='Successful'`, a `Last Run Time` in
  `MM/DD/YYYY HH:MM:SS` format and a `Type`; line endings are treated as
  spaces. A Full block also counts as the last incremental. A timestamp read from
  the Notes is only used when it is newer than the last backup Narvik already knows
  for that VM and is not in the future; a Notes timestamp that is equal to or older
  than the known value, or later than the current time, is ignored. After a successful
  incremental backup, the last backup Narvik records is the time that backup started,
  not the time it finished. The last full follows the same rule: a Notes Full
  timestamp is ignored when it is in the future or not newer than the known last
  full, and a successful full backup records its start time as the last full.
- Automatic full backups: repeats an "Incremental Forever - Full" backup when
  the last full, read from a Notes block whose `Type` ends in `- Full` or
  recorded after a successful full backup, is more than `full_backup_max_age_days`
  days old, only inside the full backup window and always oldest first; incrementals take
  priority over fulls. The window is set by three keys:
  `full_backup_unrestricted_days` (day names such as `"saturday"`, matched
  case-insensitively, full backups allowed all day), `full_backup_limited_days`
  (full backups allowed only before `full_backup_limited_until`, a 24-hour
  `HH:mm` local time from `00:00` to `23:59`, shared by all these days) and the
  time itself. Both day lists are required but may be empty. `full_backup_limited_until`
  is required only when `full_backup_limited_days` has at least one day; otherwise
  it is ignored, even when present. Each day may appear in only one list, and a
  day in neither list never gets a full backup. Not all seven days need to be listed.
  `full_backup_max_age_days` is optional: a positive integer (at least 1). When it
  is absent or an empty string, no automatic full backup is scheduled at all. A full forced by the
  duplicate GUID rule (ANS1715E) still runs regardless of this key.
- dsmc options: `dsmc_opt_file` adds `-optfile=<file>` to the backup command
  and `dsmc_asnodename` adds `-asnodename=<name>`. Both are required and must not
  be empty. `dsmc_opt_file` is either an absolute path or relative to the root directory;
  it must exist and be readable, otherwise the configuration is rejected.
- `dsmc_path` is the `dsmc.exe` to run, either an absolute path or relative to the
  root directory. It must exist and have a `.exe` extension; the process starts with
  the executable's own folder as its working directory.
- Concurrency control: caps simultaneous `dsmc` processes
  (`max_backup_threads`), starts at most one new backup per main-loop cycle (so
  consecutive starts are about 10 seconds apart, and filling `max_backup_threads`
  from empty takes that many cycles), and, by default, never starts two backups on the same
  ESXi host at the same time. Fallback: when no other VM can be started (every
  remaining candidate is blocked only by the one-per-host rule), a VM on a host
  that already runs a backup may start anyway, so the last VMs of a large run do
  not queue one after another. The host may run at most 4 backups in total,
  counting the running ones. The other rules (global limit, cluster cap, backoff,
  already active) still apply. Each concurrent backup started this way is logged
  at DEBUG level. The fallback applies to incremental and full backups.
- Cluster and resource pool priority, with caps: `priority_clusters` assigns
  each ESXi cluster an integer priority from -100 to 100; `priority_resource_pools`
  assigns a priority to a resource pool inside a named cluster; and
  `cluster_max_threads` sets a per-cluster concurrency cap (default 1000).
  Eligible VMs are ordered by cluster priority first, then resource pool
  priority, then the full VM folder path including the datacenter; higher
  priorities come first and negative ones last. VMs outside a cluster or a
  resource pool use priority 0. The per-cluster `max_threads` is an extra limit
  on concurrent backups, on top of the global thread limit and the one-per-host
  rule. Config entries naming a cluster or resource pool that does not exist
  in vCenter are logged and reported by email at most once every 24 hours.
- Failure backoff: a VM that keeps failing is retried with an increasing
  delay instead of hammering the backup server. The first retry comes after
  `backup_error_backoff_base_minutes` (default 1); each further consecutive failure
  multiplies the delay by `backup_error_backoff_factor` (default 4), capped at
  `backup_error_backoff_max_minutes` (default 720, i.e. 12 hours). All three are
  optional positive integers (at least 1), and `backup_error_backoff_base_minutes`
  must not exceed `backup_error_backoff_max_minutes`. A factor of 1 gives a constant
  delay equal to the base. The count resets after a successful backup.
- Self-healing: detects dsmc error `ANS1715E` and retries the VM with
  `-VMBACKUPUPDATEGUID` and `-mode IFFull`; a backup only counts as
  successful when `dsmc` exits 0 and reports backed-up objects in its output.
- dsmc error scanning: every line of a finished backup containing an
  `ANS<digits>E` code is logged as a warning, starting at the code and running
  to the end of the line. The critical codes `ANS1030E`, `ANS1706E`,
  `ANS4169E` and `ANS4200E` are also emailed with the timestamp and the VM
  being backed up; the same error type is not emailed again for 6 hours.
- Failed backup output: when a backup fails, every line of its output
  containing an `ANS<digits>[EW]` code is logged at INFO as `dsmc match:`,
  starting at the code and running to the end of the line. Right after, the
  complete backup output is logged line by line at DEBUG.
- Knows the special cases that snapshot backups cannot serve, and excludes
  (with an alert) VMs that have RDM disks, names unsupported by the backup
  command, duplicate names, disks whose size is not a multiple of 1 MiB,
  disks on a datastore that is not VMFS, or no single datastore cluster with a
  management class mapping. The disk size alert names each affected disk, its
  current size in KiB and the corrected size (rounded up to the next multiple
  of 1 MiB) in KiB, plus the manual command to resize it with
  `Set-HardDisk -capacityKB`. Independent disks are skipped by this size check:
  their size never excludes a VM nor appears in the alert. The single cluster is decided from the VM's
  disks: a disk on a datastore outside every datastore cluster, or disks
  spanning more than one cluster, also makes the VM ineligible, while ISO
  images attached to CD/DVD drives are ignored; a VM without disks is not
  eligible.
- Independent disks: eligible VMs that carry independent disks are still
  backed up but trigger an email alert, since snapshots may not capture them
  consistently. The alert goes to `mail_to` and, in the same message, to any
  addresses listed in the optional `mail_to_additional_on_independent_disk`
  (default: none); no other alert uses that list.
- Opt-out by tag: a configurable vSphere tag (such as
  `NAO_FAZER_BACKUP_POR_SNAPSHOT`) removes a VM from backups when it is on the
  VM itself, its cluster, its resource pool, the host running it, its own VM
  folder or any VMFS datastore or datastore cluster backing its disks; a tag on
  an ancestor folder does not apply, and folders for datastores, hosts, networks
  or other non-VM entities are never read. Tag exclusion is checked before the
  VM's own eligibility rules, so a tagged VM is not reported for unrelated
  reasons
  such as an unsupported name or disk size. Only that tag is read from vCenter,
  and only while the rule is configured. If the rule is configured and the tag
  assignments cannot be read, no VM is backed up rather than risk one the
  operator asked to skip. A configured tag that does not exist in vCenter also
  stops every backup, logged as an error (not emailed) until the tag exists or
  the rule is cleared: silently ignoring the exclusion is never an option.
- VMware Live Site Recovery placeholder VMs are skipped silently.
- Email alerts: duplicate names, inventory rule violations, disk sizes not
  aligned to 1 MiB, independent disks, critical dsmc errors and fatal errors
  are mailed through SMTP (optional SSL and authentication, credentials read
  from files; `smtp_ignore_certificate` skips validation of the SMTP server
  certificate, default `false`); a fatal exit attaches the full log.
- Monitoring hooks: writes `eligible_count.txt`, `eligible_vms.txt` and
  `pending_count.txt` so external tooling can watch the queue.
- Transmitted volume: each successful backup records the bytes sent, the sum of
  the values after `Data to Send:` in the dsmc output (`.` separators removed). The
  vCenter snapshot reads the same figure from the `Data Transmitted='<n> <KB|MB|GB|TB>'`
  value of the accepted `<Last Backup (IBM Spectrum Protect)>` block (units are powers
  of 1024; `,` is the decimal separator; a value that is not a valid number leaves the
  volume unknown). After each successful backup, `volume.txt` is rewritten with the total
  bytes of the eligible VMs whose last backup is at or after the incremental baseline.
  Each eligible VM also gets `monitoring/vm/<name>/volume.txt` with the volume of its last
  backup. A VM folder of a VM that is no longer eligible is removed when it has no
  `volume.txt`, or when that file has not been written for more than 3 days.
- Logs: one log per VM backup plus a daily-rotated main log; the configuration
  is read and validated first, so an invalid configuration is a fatal error
  reported on stdout and leaves the existing main log untouched. The main log
  is only opened (and rotated) after that, and Narvik exits with a fatal error
  if it cannot be written. Lines written to stdout before the main log was open
  are copied into it. Setting `debug` to `true` in the
  configuration enables detailed decision logs
  (inventory cache use, scheduling skips, backoff, full-backup window and
  alert suppression) for troubleshooting.
- Operations friendly: the configuration is re-read every cycle and an
  invalid reload keeps the last good one; a second instance in the same
  runtime root is refused; passwords live in files, not in the config; and
  the daemon ships in preview mode so nothing is actually backed up until
  the operator opts in.
