---
title: Pre-upgrade checklist for a major upgrade
description: Check the Operator version, cluster health, compatibility, configuration and backups before you upgrade Percona XtraDB Cluster to a new major version.
keywords: [major upgrade, pre-upgrade checklist, upgrade checker, mysql_native_password, compatibility, backup]
---

# Pre-upgrade checklist for a major upgrade

Complete every item on this checklist before you start a major upgrade, whichever [upgrade method](update-major.md#choose-an-upgrade-method) you choose. The checks find problems while the cluster still runs the current version. A problem found after the upgrade can only be fixed by a rollback.

The examples on this page use the upgrade from 8.0 to 8.4.

## Check the Operator version

To run a major upgrade, you need the Operator running version `1.21.0` or later, and `spec.crVersion` set to `1.21.0` or later. If either version is older, [upgrade the Operator and CRD](update-operator.md) and set `crVersion` first. Finish that upgrade and wait until the cluster is `ready` before you start the major upgrade. Don't combine the two upgrades in one change.

## Check the cluster health

The cluster must be healthy before you upgrade. Check that its state is `ready`:

```bash
kubectl get pxc <cluster-name> -n <namespace>
```

All Percona XtraDB Cluster Pods must be running and ready. Fix any problem first. See [Initial troubleshooting](debug.md).

## Upgrade to the latest release of your current version

Upgrade to the latest release of your current major version that is certified for your Operator version. For example, upgrade to the latest 8.0 release before you move to 8.4. Later releases contain fixes that the major upgrade relies on.

1. Check the version your cluster runs:

    ```bash
    kubectl get pxc <cluster-name> -n <namespace> -o jsonpath='{.status.pxc.version}'
    ```

2. Compare it with the [list of certified images](images.md). If it isn't the latest release of its major version, upgrade to it first. See [Upgrade to a specific version](update-minor-set-version.md).

## Save the root password

Several checks in this guide connect to the database as the `root` user. Save its password in an environment variable. The Operator keeps it in the Secret that `spec.secretsName` names, `<cluster-name>-secrets` by default:

```bash
ROOT_PASSWORD=$(kubectl get secret <cluster-name>-secrets -n <namespace> -o jsonpath='{.data.root}' | base64 --decode)
```

The commands in this guide use the `ROOT_PASSWORD` variable.

## Check compatibility with the new version

Each major version removes options, changes defaults and can deprecate features. Run the following checks against your running cluster. They cover the main pre-upgrade checks from the Percona Server for MySQL [Upgrade checklist for 8.4 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/upgrade-checklist-8.4.html), adapted to a cluster that the Operator manages.

### Run the upgrade checker

The MySQL Shell upgrade checker finds most problems before you upgrade. MySQL Shell is a client, so you run the MySQL Shell of the new version against your running cluster. You don't need a server of the new version for this.

1. Copy the configuration of your cluster from a Pod to a file on your computer:

    ```bash
    kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- cat /etc/mysql/node.cnf > /tmp/node.cnf
    ```

2. Forward the MySQL port of the Pod to your computer:

    ```bash
    kubectl port-forward pod/<cluster-name>-pxc-0 3306:3306 -n <namespace> &
    ```

3. Get the password of the `monitor` user. It has the privileges that the checker needs:

    ```bash
    kubectl get secret internal-<cluster-name> -n <namespace> -o jsonpath='{.data.monitor}' | base64 -d
    ```

4. Run the checker. The Percona Server for MySQL image of the new version, such as `percona/percona-server:8.4`, includes MySQL Shell. Enter the `monitor` password when prompted:

    ```bash
    docker run --rm -it --network host \
      -v /tmp/node.cnf:/tmp/node.cnf:ro \
      --entrypoint mysqlsh \
      percona/percona-server:8.4 \
      -- util check-for-server-upgrade \
         monitor@127.0.0.1:3306 \
         --target-version={{ pxc84recommended.split('-')[0] }} \
         --config-path=/tmp/node.cnf
    ```

    On macOS, remove `--network host` and connect to `monitor@host.docker.internal:3306` instead.

5. Fix every error the checker reports. Review every warning.

<!-- Verification: procedure from Mayank's engineering page. Flag names follow the Percona Server upgrade checklist (`--config-path`); Mayank's page uses camelCase. Her test 2026-12-21 failed with connection refused (111), likely --network host on Docker Desktop. NOT live-tested end to end. -->

### Check `AUTO_INCREMENT` columns

Starting with 8.4, `AUTO_INCREMENT` isn't allowed on `FLOAT` and `DOUBLE` columns. Find such columns:

```bash
kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
  mysql -uroot -p"$ROOT_PASSWORD" -e "
  SELECT TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE
  FROM information_schema.COLUMNS
  WHERE EXTRA LIKE '%auto_increment%' AND DATA_TYPE IN ('float', 'double');"
```

If the command returns rows, change these columns to an integer type before the upgrade.

A column in a foreign key relationship needs special treatment, because you can't change only one side of the relationship. In one session, turn off foreign key checks, change the table that defines the foreign key, and then change the table with the referenced key:

```bash
kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
  mysql -uroot -p"$ROOT_PASSWORD" -e "
  SET SESSION foreign_key_checks=0;
  ALTER TABLE <table_with_foreign_key> MODIFY <column> <integer_type>;
  ALTER TABLE <referenced_table> MODIFY <column> <integer_type> AUTO_INCREMENT;
  SET SESSION foreign_key_checks=1;"
```

<!-- Verification: foreign key procedure from the docs review, 2026-12-22. NOT live-tested. -->

### Check users for `mysql_native_password`

Percona XtraDB Cluster 8.4 turns off the `mysql_native_password` authentication plugin by default. Users that authenticate with it can't connect after the upgrade. Applications get the `Plugin 'mysql_native_password' is not loaded` error.

1. Find the users that still use the plugin:

    ```bash
    kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p"$ROOT_PASSWORD" -e "SELECT user, host FROM mysql.user WHERE plugin = 'mysql_native_password';"
    ```

2. For each application user in the list, check that the application's client library supports `caching_sha2_password`. Then switch the user to it:

    ```bash
    kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p"$ROOT_PASSWORD" -e "ALTER USER '<user>'@'<host>' IDENTIFIED WITH caching_sha2_password BY '<password>';"
    ```

    The statement sets the password again, so you must know the user's current password in plain text. There is no way to change the authentication plugin and keep the password without it.

If you can't switch a user before the upgrade, for example because you don't own the application passwords, you can turn the plugin on again in 8.4. Add `mysql_native_password=ON` to the `[mysqld]` section of your [MySQL configuration](options.md). Use this only as a temporary measure to buy time to change the users together with the password owners: MySQL 9.0 removes the plugin. See [Authentication and user management :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-breaking-changes.html#authentication-and-user-management).

<!-- Verification: MySQL 8.4 reference manual and Percona Server breaking-changes page; password note from the docs review, 2026-12-22. TODO: confirm whether mysql_native_password=ON is safe in the configuration while the cluster still runs 8.0, or must be added with the image change. Open for engineering: the Operator's own system users and ProxySQL users. -->

### Review the rest of the upgrade checklist

The checks on this page don't cover the items that depend on your applications and tools. In the [Upgrade checklist for 8.4 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/upgrade-checklist-8.4.html), review only these sections:

* Replication and operational scripts
* Plugins to components transitions
* Configuration defaults review

<!-- TODO from the docs review, 2026-12-22, waiting for a source: Percona-only reserved keywords and identifiers (the Percona Server checklist lists only MySQL 8.4 examples); "8.4 does not allow nullable columns as foreign keys" (not on the Percona Server checklist; the documented 8.4 change is restrict_fk_on_non_standard_key, ON by default, which rejects new foreign keys that reference non-unique or partial keys). -->

## Take a backup

[Make a full on-demand backup](backups-ondemand.md) right before the upgrade. If you upgrade with a new cluster, you create the new cluster from this backup. If you upgrade in place, this backup is your only way back to the previous version. The rehearsal on a test cluster shows that your backups restore.

## Rehearse the upgrade on a test cluster

Rehearse the whole upgrade on a copy of your cluster before you upgrade on production. Configuration that the new version doesn't accept and slower queries are the most common reasons to roll back a major upgrade. On a copy, you find them without risk.

1. Restore a recent backup of your cluster to a new test cluster. It can be a side cluster or a cluster in a new environment. See [Choose where to restore a backup](#choose-where-to-restore-a-backup).

2. Prepare the MySQL configuration of the test cluster for the new version, while it still runs the current version. Options that the new version removed stop it from starting. Options that exist only in the new version stop the current version from starting.

    1. List the options you set in `pxc.configuration`, or in the `<cluster-name>-pxc` ConfigMap or Secret.
    2. Compare them with the [removed server options :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-compatibility-and-removed-items.html#removed-server-options-sql-statements-and-status-variables) and the [removed system variables :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-compatibility-and-removed-items.html#removed-server-and-replication-system-variables).
    3. Remove each option that the new version removed. If the documentation names a replacement that the current version also supports, set the replacement instead. For example, replace `expire_logs_days` with `binlog_expire_logs_seconds`. Check the value format of the replacement, because it can differ.
    4. Don't add options that exist only in the new version yet. Add them after the upgrade.
    5. Apply the changed configuration and check that the test cluster is `ready` again. See [Configure MySQL options](options.md).

3. Upgrade the test cluster with the method you chose: [with a new cluster](update-major-new-cluster.md) or [in place](update-major-in-place.md).

4. Test your application on the upgraded test cluster. Changes in the query optimizer and in server defaults can make some queries slower. Options you set explicitly keep their values, and options you didn't set take the new defaults. Run your application's queries and compare the response times with your current cluster. To compare query results and timings between two servers, you can use [pt-upgrade :octicons-link-external-16:](https://docs.percona.com/percona-toolkit/pt-upgrade.html) from Percona Toolkit.

5. When the test cluster works as expected, make the same configuration changes from step 2 on your production cluster. Check that it is `ready`. Then continue with this checklist.

<!-- Verification: flow from the docs review, 2026-12-22, and Anastasia's guidance that configuration for the new version can stop the current version from starting. NOT live-tested. -->

### Choose where to restore a backup

You restore a backup to a new cluster to rehearse the upgrade, to [upgrade with a new cluster](update-major-new-cluster.md), or to roll back. The new cluster can run in one of these places:

| Where | What you need | How to restore |
|---|---|---|
| The same namespace as your cluster | A different cluster name. The Operator in the namespace manages both clusters | [Restore to a side cluster](backups-restore-side-cluster.md) |
| Another namespace of the same Kubernetes cluster | A second Operator deployed in that namespace, or the Operator in [cluster-wide mode](cluster-wide.md) | [Restore to a side cluster](backups-restore-side-cluster.md) |
| Another Kubernetes cluster | The Operator deployed there, and the backup in cloud storage, such as Amazon S3 or Azure Blob Storage | [Restore to a new Kubernetes-based environment](backups-restore-to-new-cluster.md) |

## Turn off automatic upgrades

Set `upgradeOptions.apply` to `Disabled` for the time of the upgrade, so the Operator doesn't change the images on its schedule:

```bash
kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
  --patch '{"spec": {"upgradeOptions": {"apply": "Disabled"}}}'
```

Starting with version 1.21.0, the Operator doesn't move a cluster back to an older version. If you leave `apply` on an 8.0 channel, such as `8.0-recommended`, the Operator skips the update after the upgrade and logs `downgrades are not supported`.

<!-- Verification: code-confirmed, isDowngrade in pkg/controller/pxc/version.go, main e3261d32 and later. -->

## Next steps

When every item on this checklist is done, upgrade with the method you chose in [Choose an upgrade method](update-major.md#choose-an-upgrade-method).

[Upgrade with a new cluster](update-major-new-cluster.md){.md-button} [Upgrade in place](update-major-in-place.md){.md-button}
