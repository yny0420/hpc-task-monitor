# HPC Task Monitor

HPC Task Monitor is a native macOS application for a clear, manual view of your Slurm jobs over SSH. It is read-only: it does not submit, cancel, alter, poll in the background, or notify about jobs.

![HPC Task Monitor showing job filters, color-coded tags and details for a selected job](docs/images/dashboard.png)

*Overview with simulated Slurm jobs. Select a row to see its status, project and notes.*

## What it shows

- Job ID, name, status, submission/start time, elapsed time, and exit code
- Optional **Conversations** groups from a user-configured local job registry
- Optional conversation name, thread ID, workflow route, task type, and registered paths
- Two sortable views: **Overview** for context and **Scheduler** for Slurm resources
- Scheduler details including priority, partition, QOS, nodes, CPU slots, GPUs, memory, arrays, and node/reason
- Filters for all, running, pending, ended, success, error, and cancelled jobs
- Locally defined, color-coded tags; a Special Focus list; and editable task notes

`Success` means Slurm reported `COMPLETED` with exit code `0:0`; it is not a scientific validation of the output.

## Requirements

- macOS 14 or later (Apple silicon or Intel)
- SSH key-based access to a Slurm login node
- `squeue` and `sacct` available on that login node

The application uses the system `ssh` command and can use an alias from `~/.ssh/config`. It never requests or stores an SSH password.

## Install a release build

1. Download the DMG from this repository's Releases page.
2. Drag **HPC Task Monitor** to **Applications**.
3. On first launch, Control-click the app and choose **Open** if macOS warns that the community build is not notarized.
4. Enter your SSH host or alias and Slurm username in **Connection Settings**, then choose **Save & Refresh**.

Leave SSH port and SSH username blank when they are already configured in `~/.ssh/config`.

## Configure your cluster (3.0)

Open **Connection Settings**. Create a named profile or select a saved one. Each profile is scoped by SSH destination, port, Slurm username and optional Slurm account. Changing these creates an independent profile and does not reuse job IDs, annotation tables, snapshots or rates from a different connection.

| Setting | What to enter |
| --- | --- |
| Profile name | Any descriptive name |
| SSH host/alias, port, username | Your own existing SSH configuration; use an approved login node |
| Slurm username | Your own scheduler username |
| Slurm account | Optional accounting filter; leave blank to see all your accounts |
| History | 1–365 days |
| Extra storage paths | Absolute **remote** directories, one per line (up to eight); home is automatically queried |
| Lustre quota mount | Optional remote Lustre filesystem mount; blank disables quota queries |
| Quota group | Optional authorized group; blank uses the SSH user's primary group |
| Local registry TSV and system label | Optional local file and matching system column value; leave blank to disable integration |

**Authentication:** Test your approved SSH alias in Terminal first, e.g. `ssh cluster-alias`. Existing SSH keys, agent and config (including ProxyJump) are used. Batch mode does not prompt for MFA or passwords; if your site requires interactive authentication, establish the session using your institution-approved process beforehand. The app does not change SSH settings or bypass host-key verification.

**Supported clusters:** Slurm with the queried `squeue`/`sacct` fields, a Bash login environment, and OpenSSH. Capacity monitoring uses GNU `timeout` and POSIX `df -Pk`; Lustre quotas require `lfs quota`. Other filesystems show shared capacity only. PBS/LSF and non-Lustre personal quotas are not implemented. There is no automatic scheduler discovery or job submission.

## Add job context

Slurm does not know a job's scientific purpose or the meaning of its input and output paths. Choose **Open Metadata Table** in the app to edit the local TSV file. The relevant fields are:

| Field | Meaning |
| --- | --- |
| `purpose` | A short purpose statement |
| `project` | Project label or directory |
| `input_path`, `output_path`, `script_path` | Locations related to the job |

For optional workflow integration, set the local **registry TSV** path in Connection Settings. The expected columns include `job_id`, `system`, `summary`, `project`, `script_input`, `output_path`, `remote_workdir`, `conversation`, `thread_id`, `route`, `task_type`, `notes` and `updated_at`. The registry system label must exactly match the `system` value (case-insensitive); blank matches only unlabeled rows. Use a registry scoped to the selected cluster/account. The app reads this file but never modifies it. Relative project paths are resolved relative to the parent of the registry directory, as in the original registry format. The app also maintains its own editable TSV table for jobs without registry entries.

## Organize tasks locally

Choose **Manage Tags** in the sidebar to create tags with your own names and colors. Every tag automatically becomes a task list. Select a job to assign tags, mark it as **Special Focus**, and add a free-form note. Tags, focus flags, and notes stay in the current macOS account's application-support folder; they are not sent to the cluster.

Connection profiles are saved in the current macOS user's preferences; each profile stores metadata, notes, snapshot and rate table in a separate directory under `~/Library/Application Support/HPC Task Monitor/profiles/`. This data is not packaged or included in the repository. On first upgrade from 2.x, the original saved connection and existing local files are copied to its profile, leaving old files untouched. Previously hard-coded registry and quota details must be entered in Connection Settings once; other clusters start with empty rates.

## Build from source

```bash
zsh scripts/build_app.sh
zsh scripts/build_dmg.sh
```

The first command creates `HPC Task Monitor.app`. The second creates a universal DMG in `dist/`. Builds are ad-hoc signed and are not notarized.

## Privacy and security

The repository intentionally excludes connection settings, SSH configuration, job metadata, job snapshots, logs, and built DMGs. Before publishing a fork or issue, review screenshots and text for cluster addresses, account names, and project paths. SSH commands issued by the app are limited to read-only `squeue`, `sacct`, `date`, `df`, and `lfs quota` queries.

## License and copyright

Copyright © 2026 Yang Yu.

Released under the [MIT License](LICENSE). See [NOTICE](NOTICE) for the project copyright notice.

## GPU costs and storage

Choose **GPU Costs & Storage** in the sidebar. Use **Edit Rates** to set the currency and per-partition prices for the selected profile (or edit its local JSON). New profiles ship with **no GPU prices**. The following illustrative values are not an institution's actual rates:

```json
{
  "currency": "EUR",
  "partitions": {
    "gpu-example": {"kind": "gpu", "rate_per_gpu_hour": 1.50}
  }
}
```

Use an exact partition name from Slurm and your institution's billing schedule. The currency is a three-letter code, and prices must be finite/nonnegative. If a partition charges different rates by GPU model, a single partition price is not suitable; leave it unpriced unless a common price applies.

GPU card-hours use individual job/array allocations and their full elapsed runtime in the returned history. Allocated TRES takes precedence over requested TRES; reported one-node GRES is a fallback. Pending jobs do not accrue fees; failed jobs that ran do. Unknown counts/durations and unpriced GPU hours are marked as incomplete, never guessed. Estimates are not calendar-period invoices; CPU, storage, discounts, minimum billing and taxes are not included.

The storage tab distinguishes whole-filesystem capacity (`df`) from personal/group limits (`lfs quota`, if enabled). Usage can overlap and must not be added together. Zero limit means no explicit limit reported, not zero usage. Missing quota tools or permission errors appear as unavailable. No recursive directory scans or automatic background polling are performed.

## Test

```bash
xcrun swiftc -parse-as-library app/ResourceAccounting.swift tests/ResourceAccountingTests.swift -o /tmp/hpc-resource-tests
/tmp/hpc-resource-tests
xcrun swiftc -D MONITOR_TEST -parse-as-library -swift-version 5 app/*.swift tests/ProfileTests.swift -o /tmp/hpc-profile-tests
/tmp/hpc-profile-tests
```

These tests use synthetic job records, paths and profile data without connecting to a real cluster.
