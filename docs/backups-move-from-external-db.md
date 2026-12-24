# Migrate an external database to Kubernetes with a backup and replication

You can move a MySQL database that runs outside Kubernetes to a Percona XtraDB Cluster managed by the Operator. The migration combines a physical backup made with [Percona XtraBackup :octicons-link-external-16:](https://docs.percona.com/percona-xtrabackup/latest/index.html) and asynchronous replication.

This approach keeps downtime short. Your application writes to the source until the cutover. The source keeps its data after the cutover. If the target has accepted writes, synchronize those changes back to the source before switching back; otherwise, those writes will be missing.

The source can be Percona Server for MySQL or Percona XtraDB Cluster. Test the migration in a non-production environment before you run it in production.

## How the migration works

The migration has four stages:

```mermaid
flowchart LR
    A[Back up the source] --> B[Restore the backup to the new cluster]
    B --> C[Replicate changes from the source]
    C --> D[Cut over the application]
```

1. You back up the source to cloud storage.
2. The Operator restores the backup to the new cluster. The restore copies all data, including the source's user accounts.
3. The new cluster connects to the source as an asynchronous replica. It applies the changes made after the backup. While replication runs, the new cluster is read-only.
4. You stop writes on the source and check that the new cluster has caught up. Then you stop replication and point your application to the new cluster.

<a name="requirements"></a>

## Before you start

* The source and the target must run the same major MySQL version. For example, you can migrate 8.0 to 8.0, and 8.4 to 8.4. A backup from an older major version doesn't restore to a newer one: a backup of an 8.0 source fails to restore to an 8.4 cluster. To move from 8.0 to 8.4, upgrade the source to 8.4 first.
* The source runs MySQL 8.0.22 or later. Asynchronous replication to the Operator needs this version.
* Percona XtraBackup is installed on the source host. Its major version matches the source's MySQL version. See the [Percona XtraBackup installation instructions :octicons-link-external-16:](https://docs.percona.com/percona-xtrabackup/latest/installation.html).
* The source uses GTID-based replication and writes binary logs.
* The Kubernetes cluster can reach the source on its MySQL port, `3306` by default.
* You have [supported cloud storage](backups-storage.md) that both the source and the Kubernetes cluster can reach: Amazon S3 or S3-compatible storage, or Azure Blob Storage. The examples on this page use Amazon S3.

<a name="configure-target-environment"></a>

## Prepare the target cluster

1. Create the namespace and export it as an environment variable:

    ```bash
    kubectl create namespace <my-namespace>
    export NAMESPACE=<my-namespace>
    ```

2. Deploy the Operator and create a Percona XtraDB Cluster. Use the same major MySQL version as the source. Use [Quickstart](kubectl.md) for the steps.

3. Create a file with the credentials for your storage. The Operator reads them from a [Kubernetes Secret :octicons-link-external-16:](https://kubernetes.io/docs/concepts/configuration/secret/). With `stringData`, you write the values as plain text, and Kubernetes encodes them. Modify the example [deploy/backup/backup-secret-s3.yaml :octicons-link-external-16:](https://github.com/percona/percona-xtradb-cluster-operator/tree/v{{release}}/deploy/backup/backup-secret-s3.yaml) file in the Operator repository.

    ```yaml title="backup-secret-s3.yaml"
    apiVersion: v1
    kind: Secret
    metadata:
      name: my-cluster-name-backup-s3
    type: Opaque
    stringData:
      AWS_ACCESS_KEY_ID: <your-access-key-id>
      AWS_SECRET_ACCESS_KEY: <your-secret-access-key>
    ```

4. Create the Secret:

    ```bash
    kubectl apply -f backup-secret-s3.yaml -n $NAMESPACE
    ```

5. Get the passwords of the `monitor`, `operator`, `xtrabackup` and `replication` system users. You need them to prepare the source. The Operator stores them in the `cluster1-secrets` Secret by default. Run the following command once for each user, and replace `<user_name>` with the user name:

    ```bash
    kubectl -n $NAMESPACE get secrets cluster1-secrets --template='{{"{{"}}.data.<user_name> | base64decode{{"}}"}}{{"{{"}}"\n"{{"}}"}}'
    ```

<a name="prepare-the-source-environment"></a>

## Prepare the source

1. Turn on GTID-based replication on the source, if it isn't on yet. Percona XtraDB Cluster has it on already. For Percona Server for MySQL, add the following options to the `my.cnf` configuration file and restart the server:

    ```ini
    [mysqld]
    enforce_gtid_consistency=ON
    gtid_mode=ON
    ```

2. Create the system users on the source. Use the passwords from the target cluster in place of the `monitor_password`, `operator_password`, `xtrabackup_password` and `replication_password` placeholders.

    The `replication` password must match the target's password. The target cluster connects to the source as this user. The restore resets the passwords of the other system users from the target's Secret.

    The `xtrabackup` user gets only the privileges that a backup needs. The Operator uses the same set for this user starting with version 1.21.0.

    ```sql
    CREATE USER 'monitor'@'%' IDENTIFIED BY 'monitor_password' WITH MAX_USER_CONNECTIONS 100;
    GRANT SELECT, PROCESS, SUPER, REPLICATION CLIENT, RELOAD ON *.* TO 'monitor'@'%';
    GRANT SELECT ON performance_schema.* TO 'monitor'@'%';
    GRANT SERVICE_CONNECTION_ADMIN, AUDIT_ADMIN, SYSTEM_USER ON *.* TO 'monitor'@'%';

    CREATE USER 'operator'@'%' IDENTIFIED BY 'operator_password';
    GRANT ALL ON *.* TO 'operator'@'%' WITH GRANT OPTION;

    CREATE USER 'xtrabackup'@'%' IDENTIFIED BY 'xtrabackup_password';
    GRANT RELOAD, PROCESS, LOCK TABLES, REPLICATION CLIENT, REPLICATION SLAVE ON *.* TO 'xtrabackup'@'%';
    GRANT BACKUP_ADMIN, SERVICE_CONNECTION_ADMIN, SYSTEM_VARIABLES_ADMIN ON *.* TO 'xtrabackup'@'%';
    GRANT SELECT, INSERT, DELETE ON mysql.component TO 'xtrabackup'@'%';
    GRANT SELECT, INSERT, DELETE ON mysql.func TO 'xtrabackup'@'%';
    GRANT EXECUTE ON mysql.* TO 'xtrabackup'@'%';
    GRANT SELECT ON performance_schema.log_status TO 'xtrabackup'@'%';
    -- Skip the next statement on MySQL 8.0.22 and 8.0.23. The table exists starting with 8.0.24.
    GRANT SELECT ON performance_schema.keyring_component_status TO 'xtrabackup'@'%';
    GRANT SELECT ON performance_schema.replication_group_members TO 'xtrabackup'@'%';

    CREATE USER 'replication'@'%' IDENTIFIED BY 'replication_password';
    GRANT REPLICATION SLAVE ON *.* TO 'replication'@'%';
    ```

    On MySQL 8.4, the `GRANT` statement for `monitor` returns warning 1287: the `SUPER` privilege is deprecated. You can ignore this warning. The Operator grants the same privilege to this user.

<a name="make-a-backup-in-the-source-environment"></a>

## Back up the source

1. Export the storage credentials as environment variables on the source host:

    ```bash
    export AWS_ACCESS_KEY_ID=<your-access-key-id>
    export AWS_SECRET_ACCESS_KEY=<your-secret-access-key>
    ```

2. Back up the database and upload the backup to the storage with [xbcloud :octicons-link-external-16:](https://docs.percona.com/percona-xtrabackup/latest/xbcloud-binary-overview.html). Replace the password, the bucket name and the backup name with your values:

    ```bash
    xtrabackup --backup --stream=xbstream --target-dir=/tmp/backups/ --extra-lsndir=/tmp/backups/ \
      --user=xtrabackup --password=xtrabackup_password \
      | xbcloud put --storage=s3 --parallel=10 --md5 --s3-bucket="mysql-testing-bucket" "db-test-1"
    ```

    For S3-compatible storage, also pass the storage URL to `xbcloud` with the `--s3-endpoint` option.

3. Check that the backup finished. The `xtrabackup` output ends with `completed OK!`, and the `xbcloud` output ends with `Upload completed.`

<a name="restore-from-a-backup-in-the-target-environment"></a>

## Restore the backup to the target cluster

The restore replaces all data in the target cluster. The Operator stops the cluster, restores the backup and starts the cluster again.

1. Create a restore configuration file. The [deploy/backup/restore.yaml :octicons-link-external-16:](https://github.com/percona/percona-xtradb-cluster-operator/blob/v{{release}}/deploy/backup/restore.yaml) file in the Operator repository is a full example. Replace the backup path, the Secret name and the region with your values:

    ```yaml title="restore.yaml"
    apiVersion: pxc.percona.com/v1
    kind: PerconaXtraDBClusterRestore
    metadata:
      name: restore1
    spec:
      pxcCluster: cluster1
      backupSource:
        destination: s3://mysql-testing-bucket/db-test-1
        s3:
          credentialsSecret: my-cluster-name-backup-s3
          region: us-west-2
          # For S3-compatible storage, set the storage URL:
          # endpointUrl: https://<your-storage-url>
    ```

2. Start the restore:

    ```bash
    kubectl apply -f restore.yaml -n $NAMESPACE
    ```

3. Wait until the restore finishes. It can take several minutes:

    ```bash
    kubectl get pxc-restore restore1 -n $NAMESPACE
    ```

    The restore is complete when its status is `Succeeded`.

4. Check that the cluster is ready:

    ```bash
    kubectl get pxc cluster1 -n $NAMESPACE
    ```

    The cluster status is `ready`.

During the restore, the Operator also sets up its system users on the target. It sets their passwords from the target's Secret and creates any users that are missing. It also resets the `xtrabackup` user to its reduced privileges.

To learn more about restoring a backup to a new cluster, see [Restore a backup to a new Kubernetes-based environment](backups-restore-to-new-cluster.md).

<a name="configure-asynchronous-replication-in-the-kubernetes-cluster"></a>

## Replicate changes from the source

Replication copies the changes made on the source after the backup. It keeps the target up to date until you cut over.

1. Add the `spec.pxc.replicationChannels` subsection to the `deploy/cr.yaml` file of the target cluster. Set `host` to the IP address or the host name of the source:

    ```yaml title="cr.yaml"
    spec:
      ...
      pxc:
        ...
        replicationChannels:
        - name: ps_to_pxc1
          isSource: false
          sourcesList:
            - host: <source_host>
              port: 3306
              weight: 100
    ```

2. Apply the change:

    ```bash
    kubectl apply -f deploy/cr.yaml -n $NAMESPACE
    ```

3. Get the `root` password of the target cluster:

    ```bash
    kubectl get secrets cluster1-secrets --template='{{"{{"}}.data.root | base64decode{{"}}"}}{{"{{"}}"\n"{{"}}"}}' -n $NAMESPACE
    ```

4. Connect to a Percona XtraDB Cluster node. Enter the `root` password when prompted:

    ```bash
    kubectl exec -it cluster1-pxc-0 -n $NAMESPACE -c pxc -- mysql -uroot -p
    ```

5. Check the replication status:

    ```sql
    SHOW REPLICA STATUS\G
    ```

    Replication works when the output shows the following values:

    * `Replica_IO_Running` and `Replica_SQL_Running` are `Yes`.
    * `Last_IO_Error` and `Last_SQL_Error` are empty.

!!! warning "Don't write to the target cluster before the cutover"

    While replication runs, the target cluster is in read-only mode. Application users get the `ERROR 1290 ... --read-only` error when they try to write. Users with the `SUPER` or `CONNECTION_ADMIN` privilege, such as `root` and `operator`, can still write. Their writes create transactions that exist only on the target. These transactions can break replication.

<a name="promote-the-kubernetes-cluster-as-primary"></a>

## Cut over to the target cluster

Switch your application only after the target cluster has all the changes from the source. Plan a short write downtime for this.

1. Stop writes on the source. For Percona Server for MySQL, run the following statement on the source instance. For a Percona XtraDB Cluster source, stop application writes cluster-wide and run it on every node; wait for in-flight transactions and pending Galera writes to finish applying before capturing the source GTID set:

    ```sql
    SET GLOBAL super_read_only = ON;
    ```

    From now on, the source rejects writes from all users. Your application gets errors until you point it to the target cluster.

2. Get the set of transactions on the source:

    ```sql
    SELECT @@GLOBAL.gtid_executed;
    ```

3. Check that the target cluster has all of them. Connect to a target node as in the previous section, and run the following statement. Replace `<source_gtid_executed>` with the output of the previous step:

    ```sql
    SELECT GTID_SUBSET('<source_gtid_executed>', @@GLOBAL.gtid_executed);
    ```

    The result `1` means that the target has caught up. If the result is `0`, wait a few seconds and run the statement again.

    Don't rely on `Seconds_Behind_Source: 0` in the replication status for this check. It doesn't prove that the target has received all transactions.

4. Stop replication. Delete or comment out the `replicationChannels` subsection in the `deploy/cr.yaml` file:

    ```yaml title="cr.yaml"
    spec:
      ...
      pxc:
        ...
        #replicationChannels:
        #- name: ps_to_pxc1
        #  isSource: false
        #  sourcesList:
        #    - host: <source_host>
        #      port: 3306
        #      weight: 100
    ```

5. Apply the change:

    ```bash
    kubectl apply -f deploy/cr.yaml -n $NAMESPACE
    ```

    The Operator stops replication and turns off read-only mode on the target cluster.

6. Check that the target cluster accepts writes. Connect to a target node and run the following statement:

    ```sql
    SELECT @@read_only, @@super_read_only;
    ```

    Both values are `0`. This can take a few seconds after you apply the change.

7. Point your application to the target cluster. To find the endpoint, see [Connect to Percona XtraDB Cluster](connect.md).

8. Keep the source running in read-only mode until you're sure that the application works with the target cluster. Then shut down the source.

The replication channel still appears in the `SHOW REPLICA STATUS` output on the target, with `Replica_IO_Running` and `Replica_SQL_Running` set to `No`. This is expected.

## Troubleshooting

### Backup fails with `Access denied for user 'mysql'@'localhost'`

**Symptom:** `xtrabackup` stops right after it starts. The output shows `Access denied for user 'mysql'@'localhost' (using password: YES)`.

**Cause:** The `xtrabackup` command has no `--user` option. XtraBackup then connects with the name of the operating system user.

**Fix:**

1. Add `--user=xtrabackup` to the `xtrabackup` command.
2. Run the backup again.

### Restore fails with `Failed to parse xtrabackup_info`

**Symptom:** The restore stays in the `Restoring` status for several minutes, then changes to `Failed`. The target cluster stays paused, with no Percona XtraDB Cluster Pods. The log of the restore Job shows `Failed to parse xtrabackup_info from './xtrabackup_info'`.

**Cause:** The backup comes from a source with an older major MySQL version than the target, such as an 8.0 source and an 8.4 target.

**Fix:**

1. Upgrade the source to the same major version as the target.
2. Take a new backup of the source.
3. Restore the new backup.


### Replication doesn't start

**Symptom:** In the `SHOW REPLICA STATUS` output on the target, `Replica_IO_Running` isn't `Yes`, or `Last_IO_Error` isn't empty.

**Cause:** The target cluster can't connect to the source or log in to it.

**Fix:**

1. Read the message in `Last_IO_Error`.
2. Check that the Kubernetes cluster can reach the source host and port that you set in `replicationChannels`.
3. Check that the `replication` user exists on the source and has the same password as in the target's Secret.

### Application gets `ERROR 1290` on the target cluster

**Symptom:** The application connects to the target cluster, but writes fail with `ERROR 1290 ... --read-only`.

**Cause:** Replication is still configured. The target cluster stays read-only while the `replicationChannels` subsection is in the Custom Resource.

**Fix:**

1. Point the application back to the source, if the source still accepts writes.
2. Follow the steps in [Cut over to the target cluster](#cut-over-to-the-target-cluster).

## See also

* [Set up cross-site replication](replication.md) to learn more about the `replicationChannels` options.
* [System users](users.md#system-users) to learn what each system user does.
* [Restore a backup to a new Kubernetes-based environment](backups-restore-to-new-cluster.md) for more restore examples.
* [Migration of a MySQL Database to a Kubernetes Cluster Using Asynchronous Replication :octicons-link-external-16:](https://www.percona.com/blog/migration-of-a-mysql-database-to-a-kubernetes-cluster-using-asynchronous-replication/), the blog post by Slava Sarzhan that this page is based on.
