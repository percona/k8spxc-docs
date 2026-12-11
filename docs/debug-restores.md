---
title: Troubleshoot restores
description: Find out why a Percona XtraDB Cluster restore or point-in-time restore is stuck or failed, including restores from incremental backups, and fix it.
keywords: [restore, troubleshooting, point-in-time recovery, pitr, incremental backup, backupSource]
---

# Troubleshoot restores

Use this page when a restore doesn't finish, ends in the `Failed` state, or doesn't bring back the data you expect. It explains how to find the cause and lists known issues by what you see. For backups, see [Troubleshoot backups](debug-backups.md).

## Before you start

1. You need `kubectl` access to the namespace of your cluster.
2. Export the namespace so you can copy the commands on this page. Replace `<namespace>` with your value:

    ```bash
    export NAMESPACE=<namespace>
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

## Restore issues

### Restore fails because another restore is running 

**Symptom:** `status.comments` is `unable to continue, concurrent restore job <name> running now`.

**Cause:** another restore of the same cluster is in progress.

**Fix:** wait until the other restore is `Succeeded` or `Failed`, then create the restore again.

### Restore fails because the backup isn't complete 

**Symptom:** `status.comments` contains `didn't finished yet, current state: <state>`.

**Cause:** the backup named in `spec.backupName` isn't `Succeeded`.

**Fix:** wait for the backup to succeed, or choose another backup that has the `Succeeded` status.

### Restore fails because the backup files aren't in storage 

**Symptom:** `status.comments` starts with `failed to validate restore job:` and contains `backup files not found on <destination>`, `backup not found`, or `no backups found`.

**Cause:** the Operator can't find the backup files at the destination recorded in the backup object or given in `spec.backupSource`. The files were deleted, or the destination or storage settings are wrong.

**Fix:**

1. Check the destination:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.destination}'
    ```

2. Make sure the files exist at that path in the storage, and that the storage settings and credentials in the cluster Custom Resource point to it.
3. For `backupSource`, check the `destination` and storage fields in the restore object. See [Choose `backupName` or `backupSource`](backups-restore.md#choose-backupname-or-backupsource).

### Restore fails when `backupSource` has `storageName` instead of the storage settings

**Symptom:** a restore from S3 or Azure storage fails at once. Its `spec.backupSource` has `destination` and `storageName`, but no `s3` or `azure` subsection. `status.comments` shows one of the following:

* `failed to validate restore job: failed to create restore job: nil s3 backup status storage` for a full backup
* `failed to validate restore job: failed to create restore job: resolve incremental chain: failed to get storage options: unknown storage type` for an incremental backup

**Cause:** `spec.backupSource` can point to the storage in two ways: by name with `storageName`, or with the storage settings in an `s3` or `azure` subsection. For S3 and Azure storage, the Operator reads the bucket, the credentials Secret, the region and the endpoint only from the subsection. It doesn't look up the storage that `storageName` names in `spec.backup.storages`, so the restore has no storage to read from. Restores with `backupSource` and the specified storage settings work.

**Fix:** replace `storageName` with the `s3` or `azure` subsection. Copy the values from the storage in your `deploy/cr.yaml` file. For an S3-compatible endpoint without TLS, also set `verifyTLS: false`. For example:

```yaml
spec:
  pxcCluster: cluster1
  backupSource:
    destination: s3://S3-BUCKET-NAME/BACKUP-NAME
    s3:
      bucket: S3-BUCKET-NAME
      credentialsSecret: my-cluster-name-backup-s3
      region: us-west-2
      endpointUrl: https://URL-OF-THE-S3-COMPATIBLE-STORAGE
```

For more examples, see [Restore to a new cluster](backups-restore-to-new-cluster.md).

### Restore fails because Secrets are missing {: #restore-fails-secrets-not-found}

**Symptom:** `status.comments` contains `secrets <names> not found`.

**Cause:** the restore Job needs Secrets that don't exist in the namespace, such as the storage credentials Secret.

**Fix:** create the listed Secrets in the namespace of the cluster, then create the restore again. When you restore to a new cluster, copy the storage credentials Secret first. See [Restore to a new cluster](backups-restore-to-new-cluster.md).

### Restore from an incremental backup fails because the chain is incomplete {: #restore-fails-incremental-chain-incomplete}

**Symptom:** `status.comments` contains `no incremental backups found in chain` or `was never fully uploaded`.

**Cause:** to restore an incremental backup, the Operator needs its full backup and every incremental backup up to it in storage. Some of them are missing, or the target backup didn't finish uploading.

**Fix:** restore an earlier backup in the chain, or the full backup of the chain. See [About incremental backups](backups-incremental.md).

### Point-in-time restore fails {: #restore-fails-pitr}

**Symptom:** a restore with `spec.pitr` fails with one of the following errors in `status.comments`:

| Error in `status.comments` | Cause | Fix |
|---|---|---|
| `Backup doesn't guarantee consistent recovery with PITR` | The binary logs after the backup have gaps. | See [Binlog gaps](backups-pitr-restore.md#binlog-gaps). |
| `target datetime is after the latest restorable time` | The target time is later than the backup's `status.latestRestorableTime`. | Choose an earlier time. See [Choose a recovery target](backups-pitr-restore.md#choose-a-recovery-target). |
| `invalid pitr target: latest restorable time is not known` | The backup has no `status.latestRestorableTime`. Incremental backups never have it, so a `date`-type restore can't start from one. | Start the restore from the full backup of the chain. |
| `pitr restore is not supported for pvc` | Point-in-time recovery doesn't work with backups on a Persistent Volume. | Restore from a backup in S3 or Azure storage. |

## See also

* [Restore from a backup](backups-restore.md) to choose the right restore scenario and prepare for it.
* [Troubleshoot backups](debug-backups.md) when the backup you want to restore from failed.
* [Check the logs](debug-logs.md) to find and filter the Operator and database logs.
* [Initial troubleshooting](debug.md) when the problem isn't limited to restores.
