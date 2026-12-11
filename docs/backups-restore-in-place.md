# Restore to the same cluster (in-place)

This page covers in-place restore - restoring a backup into the same cluster it was made from. For the other restore paths, see [Restore scenarios](backups-restore.md#restore-scenarios).

--8<-- "backups-restore.md:backup-prepare"

## Restore from a full backup

To restore your Percona XtraDB Cluster from a backup, define a `PerconaXtraDBClusterRestore` Custom Resource. Set the following keys:

* `spec.pxcCluster`: the name of the target cluster
* `spec.backupName`: the name of your backup

If the target cluster's passwords differ from the backup's, see [Restore the cluster when backup has different passwords](backups-restore.md#restore-the-cluster-when-a-backup-has-different-passwords) before you continue.

Pass this configuration to the Operator:

=== "via the YAML manifest"

    1. Edit the [deploy/backup/restore.yaml :octicons-link-external-16:](https://github.com/percona/percona-xtradb-cluster-operator/blob/main/deploy/backup/restore.yaml) file and specify the cluster and backup names:

        ```yaml
        apiVersion: pxc.percona.com/v1
        kind: PerconaXtraDBClusterRestore
        metadata:
          name: restore1
        spec:
          pxcCluster: cluster1
          backupName: backup1
        ```

    2. Start the restore with this command:

        ```bash
        kubectl apply -f deploy/backup/restore.yaml -n $NAMESPACE
        ```

=== "via the command line"

    You can skip creating a separate file by passing YAML content directly:

    ```bash
    cat <<EOF | kubectl apply -f-
    apiVersion: "pxc.percona.com/v1"
    kind: "PerconaXtraDBClusterRestore"
    metadata:
      name: "restore1"
    spec:
      pxcCluster: "cluster1"
      backupName: "backup1"
    EOF
    ```

### Restore from a backup using the `backupSource` option

You can use `backupSource` instead of `backupName`. See [Choose backupName or backupSource](backups-restore.md#choose-backupname-or-backupsource) for when this applies to an in-place restore. 

When using the `backupSource`, you also need to specify the destination — where the backup is stored. Take this value from the output of the `kubectl get pxc-backup -n $NAMESPACE` command.

When restoring to the same cluster, the backup storage is already defined in the cluster's configuration and you can reference it by name.

Here's the example configuration for the restore from a Persistent Volume backup:

```yaml
spec:
  pxcCluster: cluster1
  backupSource:
    destination: pvc/PVC_VOLUME_NAME
    storageName: pvc-fs
  ...
```

!!! note

    <a name="backups-headless-service"> If you need a [headless Service :octicons-link-external-16:](https://kubernetes.io/docs/concepts/services-networking/service/#headless-services) for the restore Pod (i.e. restoring from a Persistent Volume in a tenant network), mention this in the `metadata.annotations` as follows:

    ```yaml
    annotations:
      percona.com/headless-service: "true"
    ...
    ```

Apply the configuration to start the restore:

```bash
kubectl apply -f deploy/backup/restore.yaml -n $NAMESPACE
```

## Restore from an incremental backup

Restore an incremental backup the same way as a full one: set `backupName` or `backupSource` to the incremental backup. The Operator applies its full backup and every incremental backup up to it, so the whole chain must be in the same storage. To learn how incremental backups work, see [About incremental backups](backups-incremental.md).

Example with `backupName`:

```yaml
apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBClusterRestore
metadata:
  name: restore1
spec:
  pxcCluster: cluster1
  backupName: backup-incr-1
```

Example with `backupSource`. Set `destination` to the destination of the incremental backup from the `kubectl get pxc-backup -n $NAMESPACE` output, and define the storage in the `s3` or `azure` subsection:

```yaml
apiVersion: pxc.percona.com/v1
kind: PerconaXtraDBClusterRestore
metadata:
  name: restore1
spec:
  pxcCluster: cluster1
  backupSource:
    verifyTLS: true
    destination: s3://S3-BUCKET-NAME/cluster1-2026-12-01-10:00:00-full.incr/cluster1-2026-12-01-11:00:00-incr
    s3:
      bucket: S3-BUCKET-NAME
      credentialsSecret: my-cluster-name-backup-s3
      region: us-west-2
      endpointUrl: https://URL-OF-THE-S3-COMPATIBLE-STORAGE
```

After the restore, make a full backup before the next incremental one. The restore replaces the data on the database Pods, so the old chain can't continue.

## Verify the restore

--8<-- "verify-restore.md"

1. Spot-check the data you expected the backup to contain.

## Remove the recovery record after the restore

!!! warning

    A restore starts a new Galera cluster with a new cluster UUID, but the Operator keeps the `status.recovery` record of its last automatic recovery. On the next full cluster crash, the Operator compares the new UUID and `seqno` with the old record, refuses automatic recovery, and emits the `AutomaticRecoveryRefused` event. The Pods keep waiting until you intervene.

To avoid this, remove the record after the restore:

1. Wait until the restore is `Succeeded` and the cluster is `ready`.

2. Check whether the cluster has a record:

    ```bash
    kubectl get pxc $CLUSTER -n $NAMESPACE -o jsonpath='{.status.recovery}'
    ```

    If the output is empty, the Operator hasn't recovered this cluster automatically yet and you have nothing to do.

3. Remove the record. The `status` is a subresource, so you need `kubectl` 1.24 or newer:

    ```bash
    kubectl patch pxc $CLUSTER -n $NAMESPACE --type=merge --subresource=status -p '{"status":{"recovery":null}}'
    ```

The Operator records the new UUID and `seqno` the next time it recovers the cluster. If a full cluster crash has already been refused, see [When the Operator refuses automatic recovery](recovery.md#when-the-operator-refuses-automatic-recovery).

## Restore with point-in-time recovery

See [Restore with point-in-time recovery](backups-pitr-restore.md) for recovery-target options (date, GTID, or latest), how to find the GTID you need, and verification steps.
