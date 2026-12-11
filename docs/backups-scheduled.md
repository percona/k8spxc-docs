# Make scheduled backups

Backups schedule is defined in the `backup` section of the Custom
Resource and can be configured via the [deploy/cr.yaml :octicons-link-external-16:](https://github.com/percona/percona-xtradb-cluster-operator/blob/v{{release}}/deploy/cr.yaml)
file.

1. The `backup.storages` subsection should contain at least one [configured storage](backups-storage.md).

2. The `backup.schedule` subsection allows to actually schedule backups:

    * set the `backup.schedule.name` key to some arbitrary backup name (this name
        will be needed later to [restore the backup](backups-restore.md)).

    * specify the `backup.schedule.schedule` option with the desired backup
        schedule in [crontab format :octicons-link-external-16:](https://en.wikipedia.org/wiki/Cron).

    * set the `backup.schedule.storageName` key to the name of your [already configured storage](backups-storage.md).

    * you can optionally define the retention policy for backups: how many 
       backups which should be kept in the storage.

    * starting with version 1.21.0, you can optionally set the `backup.schedule.type` key to `full` or `incremental`. The default is `full`. See [Schedule incremental backups](#schedule-incremental-backups).

Here is an example of the `deploy/cr.yaml` with a scheduled Saturday night
backup kept on the Amazon S3 storage:

```yaml
...
backup:
  storages:
    s3-us-west:
      type: s3
      s3:
        bucket: S3-BACKUP-BUCKET-NAME-HERE
        region: us-west-2
        credentialsSecret: my-cluster-name-backup-s3
  schedule:
   - name: "sat-night-backup"
     schedule: "0 0 * * 6"
     retention:
        count: 3
        type: count
        deleteFromStorage: true
     storageName: s3-us-west
  ...
```

## Schedule incremental backups

!!! warning "Alpha feature"

    Incremental backups are an alpha feature and aren't recommended for production use yet. Check the [requirements for incremental backups](backups-incremental.md#requirements) before you schedule them.

To schedule incremental backups, define two schedules that use **the same** Amazon S3, S3-compatible or Azure storage: one with `type: full` and one with `type: incremental`. Each incremental backup builds on the latest full backup with the `Succeeded` status in that storage. To learn how these backups form chains, see [About incremental backups](backups-incremental.md).

The following example makes a full backup every Sunday and an incremental backup every hour:

```yaml
...
backup:
  schedule:
    - name: weekly-full
      schedule: "0 2 * * 0"
      storageName: s3-us-west
      type: full
      retention:
        type: count
        count: 4
        deleteFromStorage: true
    - name: hourly-incremental
      schedule: "0 * * * *"
      storageName: s3-us-west
      type: incremental
  ...
```

Retention works per chain:

* Only full backups of this schedule count toward `retention.count`. In this example, the Operator keeps the four latest full backups. It doesn't count or delete full backups that you made on demand.
* When the Operator deletes a full backup, it also deletes all incremental backups of its chain.

Schedule the first full backup before the first incremental one. An incremental backup fails if no full backup with the `Succeeded` status exists in the storage.

Avoid running both schedules at the same minute. When they start together, either backup can run first. If the incremental backup runs first, it goes to the chain of the previous full backup, which can be a full backup you made on demand.

## Verify a scheduled backup ran

1. List backups for the cluster and confirm the latest scheduled run shows `Succeeded`:

    ```bash
    kubectl get pxc-backup -n <namespace>
    ```

2. For more detail on a specific backup, including the error message if it failed:

    ```bash
    kubectl describe pxc-backup <backup-name> -n <namespace>
    ```

3. If the cluster has [point-in-time recovery enabled](backups-pitr.md), also confirm the backup doesn't have binlog gaps before relying on it for a PITR restore — see [Binlog gaps](backups-pitr-restore.md#binlog-gaps).
