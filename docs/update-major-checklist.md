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

## Check compatibility with the new version

Each major version removes options, changes defaults and can turn off features. Check your data, users and configuration against the changes in the version you upgrade to. For 8.4, the [Upgrade checklist for 8.4 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/upgrade-checklist-8.4.html) in the Percona Server for MySQL documentation lists all checks to make before and after the upgrade.

The following checks find the most common problems on your cluster.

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

<!-- Verification: procedure from Mayank's engineering page. Flag names follow the Percona Server upgrade checklist (`--config-path`); Mayank's page uses camelCase. NOT live-tested. Test both spellings before publishing. -->

### Check `AUTO_INCREMENT` columns

Starting with 8.4, `AUTO_INCREMENT` isn't allowed on `FLOAT` and `DOUBLE` columns. Check that none of your tables have such a column:

```bash
kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
  mysql -uroot -p -e "
SELECT TABLE_SCHEMA, TABLE_NAME, COLUMN_NAME, DATA_TYPE
FROM information_schema.COLUMNS
WHERE EXTRA LIKE '%auto_increment%' AND DATA_TYPE IN ('float', 'double');
"
```

If the query returns rows, change these columns to an integer type before the upgrade.

### Check users for `mysql_native_password`

Percona XtraDB Cluster 8.4 turns off the `mysql_native_password` authentication plugin by default. Users that authenticate with it can't connect after the upgrade. Applications get the `Plugin 'mysql_native_password' is not loaded` error.

1. Find the users that still use the plugin. Get the `root` password from the [`<cluster-name>-secrets` Secret](users.md#system-users) and run:

    ```bash
    kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p -e "SELECT user, host FROM mysql.user WHERE plugin = 'mysql_native_password'"
    ```

2. For each application user in the list, check that the application's client library supports `caching_sha2_password`. Then switch the user to it:

    ```sql
    ALTER USER '<user>'@'<host>' IDENTIFIED WITH caching_sha2_password BY '<password>';
    ```

If you can't switch a user before the upgrade, you can turn the plugin on again in 8.4. Add `mysql_native_password=ON` to the `[mysqld]` section of your [MySQL configuration](options.md). Use this only for a short time: MySQL 9.0 removes the plugin. See [Authentication and user management :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-breaking-changes.html#authentication-and-user-management).

<!-- Verification: MySQL 8.4 reference manual and Percona Server breaking-changes page. Open for engineering: the Operator's own system users and ProxySQL users. -->

## Review your MySQL configuration

The Operator passes your configuration to the server as it is. An option that the new version removed stops MySQL from starting. Fix your configuration while the cluster still runs the current version:

1. List the options you set in `pxc.configuration`, or in the `<cluster-name>-pxc` ConfigMap or Secret.
2. Compare them with the [removed server options :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-compatibility-and-removed-items.html#removed-server-options-sql-statements-and-status-variables) and the [removed system variables :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/8.4-compatibility-and-removed-items.html#removed-server-and-replication-system-variables).
3. For each removed option, do one of the following:

    * If the documentation names a replacement, set the replacement instead. For example, replace `expire_logs_days` with `binlog_expire_logs_seconds`, and `default_authentication_plugin` with `authentication_policy`. Check the value format of the replacement, because it can differ.
    * If there is no replacement, remove the option.

4. Apply the changed configuration and check that the cluster is `ready` again. See [Configure MySQL options](options.md).

Defaults also change between major versions. For example, several InnoDB defaults change in 8.4. Options you set explicitly keep their values. Options you didn't set take the new defaults, which can change performance. Review the changed defaults as part of the upgrade checklist for the new version.

<!-- TODO for Anastasia: encrypted clusters (Vault). Add the step when engineering answers whether the keyring plugin configuration must change before the upgrade. -->

## Test your workload on the new version

Changes in the query optimizer and in server defaults can make some queries slower on the new version. Performance problems are the most common reason to roll back a major upgrade. Test your real workload on the new version before you upgrade production:

1. Restore a backup of your cluster to a new test cluster. See [Restore to a side cluster](backups-restore-side-cluster.md).
2. Upgrade the test cluster to the new version. Follow [Upgrade in place](update-major-in-place.md).
3. Run your application's queries against it and compare the response times with your current cluster.

If you [upgrade with a new cluster](update-major-new-cluster.md), you can run this test on the new cluster before you switch your application to it.

To compare query results and timings between two servers, you can use [pt-upgrade :octicons-link-external-16:](https://docs.percona.com/percona-toolkit/pt-upgrade.html) from Percona Toolkit.

<!-- Verification: Marcos (support), 2026-12-17: performance is the usual reason for rollback. -->

## Turn off automatic upgrades

Set `upgradeOptions.apply` to `Disabled` for the time of the upgrade, so the Operator doesn't change the images on its schedule:

```bash
kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
  --patch '{"spec": {"upgradeOptions": {"apply": "Disabled"}}}'
```

Starting with version 1.21.0, the Operator doesn't move a cluster back to an older version. If you leave `apply` on an 8.0 channel, such as `8.0-recommended`, the Operator skips the update after the upgrade and logs `downgrades are not supported`.

<!-- Verification: code-confirmed, isDowngrade in pkg/controller/pxc/version.go, main e3261d32 and later. -->

## Take a backup

[Make a full on-demand backup](backups-ondemand.md) right before the upgrade. If you upgrade with a new cluster, you create the new cluster from this backup. If you upgrade in place, this backup is your only way back to the previous version.

Check that you can restore it: [restore it to a new cluster](backups-restore-to-new-cluster.md) and check your data there. Don't restore it in place over the cluster you upgrade.

## Next steps

When every item on this checklist is done, upgrade with the method you chose in [Choose an upgrade method](update-major.md#choose-an-upgrade-method).

[Upgrade with a new cluster](update-major-new-cluster.md){.md-button} [Upgrade in place](update-major-in-place.md){.md-button}
