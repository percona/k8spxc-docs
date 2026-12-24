---
title: Troubleshoot backups and restores
description: Find out why a Percona XtraDB Cluster backup or restore is stuck or failed, and fix it, including incremental backup chains.
keywords: [backup, restore, troubleshooting, xtrabackup, incremental backup, failed backup, pitr]
---

# Troubleshoot backups and restores

Use this page when a backup or a restore doesn't finish, ends in the `Failed` state or behaves differently from what you expect. This page explains how to find the cause and lists known issues by what you see.

## Before you start

1. You need `kubectl` access to the namespace of your cluster.
2. Export the namespace so you can copy the commands on this page. Replace `<namespace>` with your value:

    ```bash
    export NAMESPACE=<namespace>
    ```

## Diagnose a backup

Work through these steps in order. Most issues show up in the first two.

1. List the backups and check the `STATUS` column:

    ```bash
    kubectl get pxc-backup -n $NAMESPACE
    ```

    ??? example "Example output"

        ```{.text .no-copy}
        NAME      CLUSTER    TYPE          STORAGE      DESTINATION                                                                   STATUS      COMPLETED   AGE
        backup1   cluster1   full          s3-us-west   s3://my-bucket/cluster1-2026-12-01-10:00:00-full                              Succeeded   20m         21m
        backup2   cluster1   incremental   s3-us-west   s3://my-bucket/cluster1-2026-12-01-10:00:00-full.incr/cluster1-2026-12-01-11:00:00-incr   Failed                  5m
        ```
 
    | Status | What it means |
    |---|---|
    | Empty | The backup object exists, but its Job isn't created yet. The Operator waits for the cluster to be `ready` or for the backup lock |
    | `Starting` | The Operator created the backup Job |
    | `Running` | The backup is in progress |
    | `Suspended` | The Operator paused the backup Job because the cluster isn't ready |
    | `Succeeded` | The backup is complete |
    | `Failed` | The backup failed. The reason is in `status.error` |

2. For a failed backup, read the error:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.error}'
    ```

    Find the message in [Backup issues](#backup-issues) or [Incremental backup issues](#incremental-backup-issues).

3. Check the logs of the backup Job. The Job is named `xb-<backup-name>`. The Operator shortens names longer than 63 characters.

    ```bash
    kubectl logs job/xb-<backup-name> -n $NAMESPACE
    ```

4. If you use the [XtraBackup sidecar method](backups-methods.md), the backup runs in the `xtrabackup` container of a database Pod. Find that Pod and check its logs:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.sourcePod}'
    kubectl logs <source-pod> -c xtrabackup -n $NAMESPACE
    ```

    The `status.sourcePod` field is available in Operator 1.21.0 and later.

5. If the status is empty or doesn't change, check the Operator log for messages about this backup. If the Operator runs in a different namespace from the cluster, use that namespace in this command:

    ```bash
    kubectl logs deploy/percona-xtradb-cluster-operator -n $NAMESPACE | grep <backup-name>
    ```

## Diagnose a restore

1. List the restores and check the `STATUS` column:

    ```bash
    kubectl get pxc-restore -n $NAMESPACE
    ```

    A restore moves through `Starting`, `Stopping Cluster`, `Restoring`, `Preparing Cluster`, `Point-in-time recovering` if you requested PITR, and `Starting Cluster`. It ends in `Succeeded` or `Failed`.

2. For a failed restore, read the reason from `status.comments`:

    ```bash
    kubectl get pxc-restore <restore-name> -n $NAMESPACE -o jsonpath='{.status.comments}'
    ```

    Find the message in [Restore issues](#restore-issues).

3. Check the logs of the restore Jobs. A restore creates these Jobs:

    * `restore-job-<restore-name>-<cluster-name>` downloads the backup.
    * `prepare-job-<restore-name>-<cluster-name>` prepares the data. For an incremental backup, its log lists the applied incremental backups in the `Incrementals:` line.
    * `pitr-job-<restore-name>-<cluster-name>` replays binary logs if you requested point-in-time recovery.

    ```bash
    kubectl logs job/restore-job-<restore-name>-<cluster-name> -n $NAMESPACE
    kubectl logs job/prepare-job-<restore-name>-<cluster-name> -n $NAMESPACE
    ```

## Backup issues

### Status stays empty

**Symptom:** `kubectl get pxc-backup` shows no status for the backup, and no `xb-<backup-name>` Job exists.

**Cause:** the Operator doesn't start the backup yet. The Operator log says why:

* `Cluster is not ready for backup`: the cluster isn't in the `ready` state.
* `Another backup is holding the lock`: another backup is running, and this backup must wait for it. This happens when `backup.allowParallel` is `false`, and always between two incremental backups.
* `Could not prepare the backup job, retrying`: for an incremental backup, the Operator can't reach the database Pod of its chain. See [Incremental backup status stays empty](#incremental-backup-pod-unavailable).

**Recovers by itself:** yes when the cluster becomes `ready` or the other backup finishes. If you set `startingDeadlineSeconds`, the backup fails when that time passes. It has no default, so without it a backup waits without a time limit.

**Risk to data:** none. Existing backups aren't affected, but you don't get a new one until it starts.

**Fix:**

1. Check the Operator log for one of these messages:

    ```bash
    kubectl logs deploy/percona-xtradb-cluster-operator -n $NAMESPACE | grep -E "not ready for backup|holding the lock|Could not prepare the backup job"
    ```

2. If the cluster isn't ready, find out why with `kubectl get pxc -n $NAMESPACE` and fix it first. See [Initial troubleshooting](debug.md).
3. If another backup holds the lock, wait for it to finish, or delete it if you don't need it.

### Backup is `Suspended` 

**Symptom:** the backup status is `Suspended`.

**Cause:** the cluster stopped being `ready` while the backup Job existed, and not all Percona XtraDB Cluster Pods are ready. The Operator suspends the Job so that the backup doesn't load an unhealthy cluster.

**Recovers by itself:** yes. The Operator resumes the Job when the cluster is ready again. If you set `suspendedDeadlineSeconds`, the backup fails when it stays suspended longer than that, and the Operator deletes its Job.

**Risk to data:** none.

**Fix:**

1. Find out why the cluster isn't ready and fix it. See [Initial troubleshooting](debug.md).
2. If you must take a backup of a cluster that isn't ready, set `unsafeFlags.backupIfUnhealthy` to `true`. Treat such a backup as best effort only. See [`unsafeFlags.backupIfUnhealthy`](operator.md#unsafeflagsbackupifunhealthy).

### Fails with `deadline seconds exceeded` 

**Symptom:** `status.error` is one of the following:

* `starting deadline seconds exceeded: deadline exceeded`
* `running deadline seconds exceeded: deadline exceeded`
* `suspended deadline seconds exceeded: deadline exceeded`

**Cause:** the backup spent longer than the configured time in one phase:

* `startingDeadlineSeconds`: from creating the backup object until the Operator creates the Job. See [Status stays empty](#status-stays-empty).
* `runningDeadlineSeconds`: from creating the Job until the backup is `Running`. The default is 1200 seconds. A Job Pod that can't be scheduled or can't pull its image causes this.
* `suspendedDeadlineSeconds`: time in the `Suspended` state. See [Backup is `Suspended`](#backup-is-suspended).

**Fix:**

1. Fix the cause of the delay. For the running deadline, check the Job Pod with `kubectl describe pod -l job-name=xb-<backup-name> -n $NAMESPACE`.
2. Create a new backup. If the backups regularly need more time, increase the deadline in the `backup` section of the Custom Resource or in the backup object. See [Backup Custom Resource options](backup-cr.md).

### Fails with `storage <name> doesn't exist` 

**Symptom:** `status.error` is `storage <name> doesn't exist`.

**Cause:** `spec.storageName` in the backup object doesn't match any storage in the `backup.storages` section of the cluster Custom Resource.

**Fix:**

1. List the configured storages:

    ```bash
    kubectl get pxc <cluster-name> -n $NAMESPACE -o jsonpath='{.spec.backup.storages}'
    ```

2. Create a new backup with a storage name from that list, or add the storage to the Custom Resource. See [Configure storage for backups](backups-storage.md).

### Fails with `pvc backups are not supported` 

**Symptom:** `status.error` is `pvc backups are not supported when 'XtrabackupSidecar' feature flag is enabled`.

**Cause:** the `XtrabackupSidecar` feature gate is turned on, and the sidecar method can't write backups to a Persistent Volume.

**Fix:** use an S3, S3-compatible or Azure storage for backups, or turn off the feature gate. The feature gate applies to every cluster this Operator manages. See [Backup methods](backups-methods.md).

### Fails while writing to storage

**Symptom:** the backup is `Failed`, and the backup Job or `xtrabackup` container log shows errors from `xbcloud`, such as access denied, a missing bucket or `x509: certificate signed by unknown authority`.

For an incremental backup, the error can come before the Operator creates the Job, when it reads the previous backup of the chain from storage. Then the `status.error` shows `xbcloud` error. For example, `xbcloud: Probe failed. Please check your credentials and endpoint settings.`

**Cause:** the Operator can't write to the storage. Common causes are wrong credentials in the Secret, a wrong bucket, region or endpoint, missing permissions, or a storage endpoint that uses a custom certificate authority.

**Fix:**

1. Check the storage configuration and the credentials Secret. See [Configure Amazon S3 or S3-compatible storage](backups-storage-s3.md) or [Configure Microsoft Azure Blob storage](backups-storage-azure.md).
2. For a custom certificate authority, provide the CA bundle. See [Configure TLS verification with custom certificates](backups-storage-s3.md#configure-tls-verification-with-custom-certificates).
3. Create a new backup.

## Incremental backup issues

Incremental backups are available in Operator 1.21.0 and later. To learn how backup chains work, see [About incremental backups](backups-incremental.md).

### Incremental backups wait for each other 

**Symptom:** an incremental backup keeps an empty status while another incremental backup runs, even though `backup.allowParallel` is `true`. The Operator log says `Another backup is holding the lock`.

**Cause:** incremental backups run one at a time, so that each one starts from the end of the previous one. A full backup doesn't block an incremental one when `backup.allowParallel` is `true`.

**Recovers by itself:** yes, when the other backup finishes.

**Fix:** none needed. Don't schedule incremental backups more often than they take to complete.

### Status stays empty because the source Pod is unavailable

**Symptom:** an incremental backup keeps an empty status. The Operator log repeats `Could not prepare the backup job, retrying` with a reason like `ask the xtrabackup sidecar on <pod> about <backup>: rpc error: code = Unavailable`.

**Cause:** every backup of a chain comes from the same database Pod, recorded in `status.sourcePod`. That Pod doesn't exist or isn't reachable, for example after you scale the cluster down or while the Pod can't be scheduled.

**Recovers by itself:** yes, when the Pod is back and the cluster is `ready`. Without `startingDeadlineSeconds`, the backup waits without a time limit. With it, the backup fails with `starting deadline seconds exceeded: deadline exceeded`, and the failed backup [blocks the chain](#incremental-backup-fails-chain-has-failed).

**Risk to data:** none for existing backups.

**Fix:**

1. Find the Pod of the chain:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.sourcePod}'
    ```

2. Bring that Pod back, for example by restoring the cluster size. If you can't, make a full backup to start a new chain on another Pod.

### Failure because of the cluster setup 

**Symptom:** `status.error` is one of the following:

* `incremental backups require crVersion 1.21.0 or newer, this cluster is on <version>`
* `incremental backups require the 'XtrabackupSidecar' feature gate to be enabled`
* `incremental backups are not supported on storage "<name>" of type "filesystem", only s3 and azure storages can hold a backup chain`

**Cause:** the cluster doesn't meet the requirements for incremental backups.

**Fix:** meet the requirements listed in [About incremental backups](backups-incremental.md), then create a new full backup and start the chain from it.

### Error with `no full backup found in storage`

**Symptom:** `status.error` contains `no full backup found in storage`.

**Cause:** an incremental backup needs a full backup to build on. The Operator found no full backup of this cluster with the `Succeeded` status in the same storage.

**Fix:** make a full backup to the same storage, wait until it's `Succeeded`, then create the incremental backup again. See [Make on-demand backup](backups-ondemand.md).

### Base backup doesn't match incremental

**Symptom:** `status.error` contains one of the following:

* `base backup <namespace>/<name> is in storage "<storage>", which is not the storage of incremental backup <namespace>/<name>`
* `base backup <namespace>/<name> belongs to cluster "<cluster>", which is not the cluster of incremental backup <namespace>/<name>`
* `only a full backup can be the base of a chain`
* `get base backup <namespace>/<name>: PerconaXtraDBClusterBackup.pxc.percona.com "<name>" not found`

**Cause:** the backup named in `spec.incrementalBaseBackupName` doesn't exist or can't be the base of this backup. It must be a full backup of the same cluster, in the same storage.

**Fix:** set `spec.incrementalBaseBackupName` to a suitable full backup, or remove the field to use the latest full backup in the storage. Then create the backup again.

### `source cannot be known` 

**Symptom:** `status.error` contains `base backup <name> source cannot be known, specify spec.sourcePod`.

**Cause:** every backup in a chain must come from the same database Pod. The base backup doesn't record which Pod it came from. This happens with full backups taken before the `XtrabackupSidecar` feature gate was turned on or before Operator 1.21.0.

**Fix:** make a new full backup, wait until it's `Succeeded`, then create the incremental backup again.

### Failure because the node's data was replaced 

**Symptom:** `status.error` contains `so that node's data has been replaced since: take a full backup to start a new chain`.

**Cause:** the database Pod that the chain is pinned to has new data since the previous backup in the chain. This happens after a restore, or when the node received a full copy of the data from another node through SST.

**Recovers by itself:** no. The chain can't continue.

**Risk to data:** none for existing backups. You can still restore any backup in the old chain.

**Fix:** make a full backup to start a new chain. After every restore, make a full backup before the next incremental one.

### Subsequent backups fail because the chain has a failed backup 

**Symptom:** `status.error` contains `is not succeeded, so this chain cannot be extended`.

**Cause:** another incremental backup in the same chain failed. A new incremental can't build on a chain with a failed member. The new backup fails too and becomes another failed member of the chain, so every retry adds one more. A backup that failed because of `startingDeadlineSeconds` also counts.

**Fix:**

1. Find all failed backups of the chain. The error doesn't name them. Failed backups of a chain have `Failed` in the `STATUS` column and a destination in the same `<full backup>.incr` directory:

    ```bash
    kubectl get pxc-backup -n $NAMESPACE
    ```

2. Delete all of them, then create the incremental backup again:

    ```bash
    kubectl delete pxc-backup <failed-backup-name> <failed-backup-name> -n $NAMESPACE
    ```

    Alternatively, make a full backup to start a new chain.

### Next increment fails because the newest backup in the chain is being deleted 

**Symptom:** `status.error` contains `the newest backup in this chain, <name>, is being deleted`.

**Cause:** you deleted the newest backup of the chain while the new incremental backup was preparing to start from it.

**Fix:** wait until the deletion finishes, then create the incremental backup again. Alternatively, make a full backup to start a new chain.

### Deleted incremental backup stays in `Terminating` 

**Symptom:** after `kubectl delete pxc-backup`, the incremental backup object doesn't go away. `kubectl get pxc-backup` still shows it with its old status, such as `Succeeded`. Its `metadata.deletionTimestamp` is set, its `metadata.finalizers` still contains `percona.com/delete-backup`, and the Operator log says `Cannot delete incremental backup which is in middle of the chain`.

**Cause:** the backup is in the middle of its chain, and later backups in the chain need it. The Operator only deletes the newest backup in a chain.

**Recovers by itself:** yes, once you delete the later backups in the chain. Then the Operator deletes this one.

**Risk to data:** none. The Operator keeps the backup files in storage until it can delete the backup.

**Fix:** delete the later incremental backups in the chain, starting from the newest. To remove the whole chain, delete its full backup. See [Delete the unneeded backup](backups-delete.md).

## Restore issues

### Restore fails because another restore is running {: #restore-fails-concurrent-restore}

**Symptom:** `status.comments` is `unable to continue, concurrent restore job <name> running now`.

**Cause:** another restore of the same cluster is in progress.

**Fix:** wait until the other restore is `Succeeded` or `Failed`, then create the restore again.

### Restore fails because the backup isn't complete {: #restore-fails-backup-not-finished}

**Symptom:** `status.comments` contains `didn't finished yet, current state: <state>`.

**Cause:** the backup named in `spec.backupName` isn't `Succeeded`.

**Fix:** wait for the backup to succeed, or choose another backup that has the `Succeeded` status.

### Restore fails because the backup files aren't in storage {: #restore-fails-backup-files-not-found}

**Symptom:** `status.comments` starts with `failed to validate restore job:` and contains `backup files not found on <destination>`, `backup not found`, or `no backups found`.

**Cause:** the Operator can't find the backup files at the destination recorded in the backup object or given in `spec.backupSource`. The files were deleted, or the destination or storage settings are wrong.

**Fix:**

1. Check the destination:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.destination}'
    ```

2. Make sure the files exist at that path in the storage, and that the storage settings and credentials in the cluster Custom Resource point to it.
3. For `backupSource`, check the `destination` and storage fields in the restore object. See [Choose `backupName` or `backupSource`](backups-restore.md#choose-backupname-or-backupsource).

### Restore with `backupSource.storageName` fails {: #restore-fails-backupsource-storagename}

**Symptom:** a restore with `spec.backupSource.destination` and `spec.backupSource.storageName` fails at once. `status.comments` is one of the following:

* `failed to validate restore job: failed to create restore job: resolve incremental chain: failed to get storage options: unknown storage type`
* `failed to validate restore job: failed to create restore job: nil s3 backup status storage`

**Cause:** the Operator doesn't take the storage settings from the storage named in `storageName`.

**Fix:** instead of `storageName`, set the storage fields in `spec.backupSource`: the `s3` or `azure` subsection with the bucket or container, the credentials Secret, the region and the endpoint, as in your `deploy/cr.yaml` file. For an S3-compatible endpoint without TLS, also set `verifyTLS: false`. See [Restore to a new cluster](backups-restore-to-new-cluster.md).

### Restore fails because Secrets are missing {: #restore-fails-secrets-not-found}

**Symptom:** `status.comments` contains `secrets <names> not found`.

**Cause:** the restore Job needs Secrets that don't exist in the namespace, such as the storage credentials Secret.

**Fix:** create the listed Secrets in the namespace of the cluster, then create the restore again. When you restore to a new cluster, copy the storage credentials Secret first. See [Restore to a new cluster](backups-restore-to-new-cluster.md).

### Restore from an incremental backup fails because the chain is incomplete {: #restore-fails-incremental-chain-incomplete}

**Symptom:** `status.comments` contains `no incremental backups found in chain` or `was never fully uploaded`.

**Cause:** to restore an incremental backup, the Operator needs its full backup and every incremental backup up to it in storage. Some of them are missing, or the target backup didn't finish uploading.

**Fix:** restore an earlier backup in the chain, or the full backup of the chain. See [About incremental backups](backups-incremental.md).

### Point-in-time restore fails {: #restore-fails-pitr}

**Symptom:** a restore with `spec.pitr` fails with one of the following in `status.comments`:

* `Backup doesn't guarantee consistent recovery with PITR`
* `target datetime is after the latest restorable time`
* `pitr restore is not supported for pvc`
* `invalid pitr target: latest restorable time is not known`

**Cause and fix:**

* For `Backup doesn't guarantee consistent recovery with PITR`, the binary logs after the backup have gaps. See [Binlog gaps](backups-pitr-restore.md#binlog-gaps).
* For `target datetime is after the latest restorable time`, choose a time before the backup's `status.latestRestorableTime`. See [Choose a recovery target](backups-pitr-restore.md#choose-a-recovery-target).
* For `invalid pitr target: latest restorable time is not known`, the backup has no `status.latestRestorableTime`. Incremental backups never have it, so a `date`-type restore can't start from one. Start from the full backup of the chain.
* For `pitr restore is not supported for pvc`, restore from a backup in S3 or Azure storage. Point-in-time recovery doesn't work with backups on a Persistent Volume.

## See also

* [Restore from a backup](backups-restore.md) to choose the right restore scenario and prepare for it.
* [Check the logs](debug-logs.md) to find and filter the Operator and database logs.
* [Initial troubleshooting](debug.md) when the problem isn't limited to backups and restores.
