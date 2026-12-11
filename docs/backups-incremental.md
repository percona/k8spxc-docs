---
title: About incremental backups
description: Learn how incremental backup chains work in Percona Operator for MySQL based on Percona XtraDB Cluster, what they need, and their limits.
keywords: [incremental backup, backup chain, xtrabackup, base backup, lsn, restore]
---

# Incremental backups

!!! admonition "Version added: [1.21.0](ReleaseNotes/Kubernetes-Operator-for-PXC-RN1.21.0.md)"

!!! warning "Alpha feature"

    Incremental backups are an alpha feature and aren't recommended for production use yet.

A full backup copies the whole dataset every time. As your database grows, full backups take longer to upload and cost more to store. Incremental backups upload only the pages that changed since the previous backup. This gives you:

* **More restore points.** For example, keep a weekly full backup and add an incremental backup every hour. You get a restore point every hour without storing a full copy each time, so you lose less data when you need to restore.
* **Lower storage costs.** Each incremental backup holds only the changes, not another full copy of the data.
* **Smaller uploads.** Less data goes over the network to your storage with every backup.
* **Faster point-in-time recovery.** When you start from a recent incremental backup, the Operator replays fewer binary logs to reach the recovery point.

Incremental backups are available only with the [XtraBackup sidecar method](backups-methods.md#xtrabackup-sidecar-method-tech-preview) and work with the S3 and Azure storages.

## Backup chains

Incremental backups form a chain. A chain starts with one **full** base backup on the **same** storage. The Operator checks that a valid full backup exists before it starts an incremental one. Each incremental backup starts at the LSN where the previous backup in the chain ended.

```mermaid
flowchart LR
    F["Full backup<br/>(base)"] --> I1["Incremental 1<br/>changes since the base"]
    I1 --> I2["Incremental 2<br/>changes since incremental 1"]
    I2 --> I3["Incremental 3<br/>changes since incremental 2"]
```

By default, the Operator adds an incremental backup to the chain of the **latest** full backup with the `Succeeded` status in the same storage. To start an incremental chain from a specific full backup instead, name that backup in the `spec.incrementalBaseBackupName` option. The new backup goes to the end of that chain: it starts where the newest backup of the chain ended.

Incremental backups run one at a time: an incremental backup waits until any other running incremental backup finishes, even if you set `backup.allowParallel` to `true`. With `backup.allowParallel` set to `true`, an incremental backup and a full backup can run at the same time.

## How incremental backups work

1. You [make an on-demand backup](backups-ondemand.md) with `type: incremental`, or [configure a schedule](backups-scheduled.md#schedule-incremental-backups) that makes incremental backups.
2. The Operator finds the base: the latest full backup of the cluster with the `Succeeded` status in the same storage, or the backup you name in `spec.incrementalBaseBackupName`.
3. The Operator adds the `percona.com/base-backup-name` annotation to the incremental backup. The annotation names the base backup and links the incremental backup to its chain.
4. The Operator checks that the database Pod of the chain still has the same data, then starts the backup from the point where the previous backup of the chain ended.
5. The sidecar container on that Pod streams the changes to the chain's directory in storage.

Each node has its own LSN sequence, so all backups of a chain come from the same source - the database Pod that made the base backup. The Operator records it in `status.sourcePod`. If this Pod gets new data through [SST](glossary.md#sst) or through a restore, the chain can't continue. Make a new full backup to start a new chain.

!!! warning

    Don't edit or remove the `percona.com/base-backup-name` annotation on an incremental backup. Without it, the Operator can't tell which chain the backup belongs to. Further incremental backups and deletions in that chain then fail.

Incremental backups work with [data-at-rest encryption](encryption.md) and with [compressed backups](backups-compress.md).

### Where the chain is stored

Each chain has its own directory next to its base backup, so the Operator can find the whole chain from the storage alone. 

```{.text .no-copy}
<prefix>/cluster1-2026-11-06-09:23:43-full
<prefix>/cluster1-2026-11-06-09:23:43-full.incr/cluster1-2026-11-06-09:24:31-incr
```

## Restore from an incremental backup

You restore an incremental backup the same way as a full one: name the backup in the restore object. The Operator applies the base backup and then every incremental backup up to the one you named, in order.

```mermaid
flowchart LR
    F["Full backup"] --> I1["Incremental 1"] --> I2["Incremental 2"] -.- I3["Incremental 3"]
    R(["Restore to incremental 2"]) -. applies .-> F
    R -. applies .-> I1
    R -. applies .-> I2
```

If any backup of the chain up to your target is missing in storage, the restore fails.

An incremental backup can also be the starting point for [point-in-time recovery](backups-pitr-restore.md). The Operator then replays fewer binary logs than from the full backup alone. This works for the `latest` recovery type. A `date`-type restore can't start from an incremental backup, because incremental backups have no `status.latestRestorableTime`; start it from the full backup of the chain.

!!! note "Plan for restore time"

    A restore takes longer as the chain grows, because the Operator applies the full backup and then every incremental backup up to your target, one by one. Make full backups regularly to keep chains short and restores fast.

## Delete incremental backups

Later incremental backups depend on the earlier ones, so the Operator deletes a chain from its end. See [Delete incremental backups](backups-delete.md#delete-incremental-backups) for how deletion works and how to check it.

## Requirements

Incremental backups require the following:

* **The XtraBackup sidecar backup method.** Enable it with the `PXCO_FEATURE_GATES=XtrabackupSidecar=true` environment variable in the Operator Deployment. This setting applies to all clusters this Operator manages. See [Backup methods](backups-methods.md#xtrabackup-sidecar-method-tech-preview).
* **Cloud storage: Amazon S3, S3-compatible or Azure Blob.** Persistent Volume storage isn't supported. See [Configure storage for backups](backups-storage.md).
* **Operator 1.21.0 or later**, with `crVersion` set to 1.21.0 or later.
* **A full backup made with the sidecar method**, with the `Succeeded` status, in the same storage. Full backups made with the default SST method can't start a chain.

## Limitations

* A chain can't continue after its database Pod gets new data through SST or after a restore. Make a full backup after every restore.
* A failed incremental backup blocks its chain. Every incremental backup you try on a blocked chain fails too and blocks it as well. Delete all failed backups of the chain to continue it, or make a full backup to start a new chain.

## Next steps

[Make an incremental backup](backups-ondemand.md){.md-button}

## See also

* [Make scheduled backups](backups-scheduled.md) to set up full and incremental backups on a schedule.
* [Restore from a backup](backups-restore.md) to choose the right restore scenario.
* [Troubleshoot backups](debug-backups.md#incremental-backup-issues) when an incremental backup fails.
