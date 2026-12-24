# Make on-demand backup

## Before you begin

1. Export the namespace as an environment variable. Replace the `<namespace>` placeholder with your value:

    ```bash
    export NAMESPACE=<namespace>
    ```

2. Check the configuration of the `PerconaXtraDBCluster` Custom Resource. Verify that you have [configured backup storage](backups-storage.md) and specified its configuration in the `backup.storages` subsection of the Custom Resource.

## Backup steps

To make an on-demand backup, use
*a special backup configuration YAML file*. The example of such file is
[deploy/backup/backup.yaml :octicons-link-external-16:](https://github.com/percona/percona-xtradb-cluster-operator/blob/v{{release}}/deploy/backup/backup.yaml)

1. Specify the following keys for the backup type you need:

    === "Full backup"

        * Set the `metadata.name` key to assign a name to the backup. You will use it to make a [restore](backups-restore.md)
        * Set the `spec.pxcCluster` key to the name of your cluster
        * Set the `spec.storageName` key to a storage configuration defined in your `deploy/cr.yaml` file.
        * Optionally, add the `percona.com/delete-backup` entry under `metadata.finalizers` to enable deletion of backup files from a backup storage when the backup object is removed (manually or by schedule).

        Here's the example configuration:

        ```yaml
        apiVersion: pxc.percona.com/v1
        kind: PerconaXtraDBClusterBackup
        metadata:
          finalizers:
            - percona.com/delete-backup
          name: backup1
        spec:
          pxcCluster: cluster1
          storageName: fs-pvc
        ```

    === "Incremental backup"

        !!! warning "Alpha feature"

            Incremental backups are an alpha feature and aren't recommended for production use yet.

        Before you make an incremental backup, check that you meet the [requirements for incremental backups](backups-incremental.md#requirements). 
        
        To learn how the Operator builds a chain of incremental backups, see [About incremental backups](backups-incremental.md).
        
        You need a full backup with the `Succeeded` status in the same storage. If you don't have one, make it first using the steps from the **Full backup** tab, but set `spec.storageName` to **the same cloud storage as the incremental backup** (`s3-us-west` in the examples below).

        * Set the `metadata.name` key to assign a name to the backup.
        * Set the `spec.pxcCluster` key to the name of your cluster.
        * Set the `spec.storageName` key to an Amazon S3, S3-compatible or Azure storage defined in your `deploy/cr.yaml` file. Use the same storage as the full backup.
        * Set the `spec.type` key to `incremental`.
        * Optionally, set the `spec.incrementalBaseBackupName` key to the name of a full backup. The Operator adds the new backup to the end of that full backup's chain. If you don't set it, the Operator uses the chain of the latest full backup with the `Succeeded` status in the same storage.

        Here's the example configuration that builds on the latest full backup:

        ```yaml
        apiVersion: pxc.percona.com/v1
        kind: PerconaXtraDBClusterBackup
        metadata:
          name: backup-incr-1
        spec:
          pxcCluster: cluster1
          storageName: s3-us-west
          type: incremental
        ```

        Here's the example configuration that builds on a specific full backup, `backup1`:

        ```yaml
        apiVersion: pxc.percona.com/v1
        kind: PerconaXtraDBClusterBackup
        metadata:
          name: backup-incr-2
        spec:
          pxcCluster: cluster1
          storageName: s3-us-west
          type: incremental
          incrementalBaseBackupName: backup1
        ```

2. Start the backup process:

    ```bash
    kubectl apply -f deploy/backup/backup.yaml -n $NAMESPACE
    ```

## Verify the backup

1. Track the backup process by checking the status of the Backup object:

    ```bash
    kubectl get pxc-backup -n $NAMESPACE -w
    ```

    The `-w` flag instructs the Operator to provide real-time updates about the backup progress. The `Succeeded` status indicates that a backup is completed. The `TYPE` column shows whether the backup is `full` or `incremental`.

    ??? example "Expected output"

        ```{.text .no-copy}
        NAME      CLUSTER    TYPE   STORAGE   DESTINATION                              STATUS      COMPLETED   AGE
        backup1   cluster1   full   fs-pvc    pvc/xb-backup1-20251201102237-8f7b3390   Succeeded   3s          76s
        ```

2. View detailed information about the backup using the `kubectl describe` command:
    
    ```bash
    kubectl describe pxc-backup -n $NAMESPACE 
    ```

    The `Status` section of the output provides useful details about the backup state, the error message in case of issues with the backup, and the storage details.

    ??? example "Sample output"

        ```{.text .no-copy}
        Name:         backup1
        Namespace:    <my-namespace>
        Labels:       <none>
        Annotations:  <none>
        API Version:  pxc.percona.com/v1
        Kind:         PerconaXtraDBClusterBackup
        Metadata:
          Creation Timestamp:  2025-12-01T10:22:37Z
          Generation:          1
          Resource Version:    1764584633525183013
          UID:                 8f7b3390-fa7a-4c37-85f2-9037c093589f
        Spec:
          Pxc Cluster:   cluster1
          Storage Name:  fs-pvc
        Status:
          Completed:    2025-12-01T10:23:50Z
          Destination:  pvc/xb-backup1-20251201102237-8f7b3390
          Image:        perconalab/percona-xtradb-cluster-operator:main-pxc8.0-backup
          Pvc:
            Access Modes:
              ReadWriteOnce
            Resources:
              Requests:
                Storage:             6G
            Storage Class Name:      standard-rwo
            Volume Mode:             Filesystem
            Volume Name:             pvc-5238d6db-f40a-4608-8f8e-d0d74f328de9
        ```

3. For an incremental backup, check which chain and database Pod it belongs to. The destination is in the directory of its full backup, with the `.incr` suffix. The source Pod is the same as for the full backup:

    ```bash
    kubectl get pxc-backup <backup-name> -n $NAMESPACE -o jsonpath='{.status.destination}{"\n"}{.status.sourcePod}{"\n"}'
    ```

    ??? example "Sample output"

        ```{.text .no-copy}
        s3://my-bucket/cluster1-2026-12-01-10:00:00-full.incr/cluster1-2026-12-01-11:00:00-incr
        cluster1-pxc-1
        ```

4. If the cluster has [point-in-time recovery enabled](backups-pitr.md), also confirm the backup doesn't have binlog gaps before relying on it for a PITR restore. Check the Backup object's `status.conditions` for a `PITRReady` condition set to `False` — see [Binlog gaps](backups-pitr-restore.md#binlog-gaps) for what this means and how to proceed anyway if needed.

## Troubleshooting

If the backup doesn't start or ends in the `Failed` state, see [Troubleshoot backups](debug-backups.md). 
