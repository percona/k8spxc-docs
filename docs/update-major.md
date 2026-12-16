---
title: Upgrade Percona XtraDB Cluster from 8.0 to 8.4
description: Prepare for and run a major upgrade of Percona XtraDB Cluster from 8.0 to 8.4 with the Operator, then verify the cluster.
keywords: [major upgrade, 8.0 to 8.4, upgrade, Percona XtraDB Cluster, mysql_native_password, rolling upgrade]
---

# Upgrade Percona XtraDB Cluster from 8.0 to 8.4

A major upgrade moves Percona XtraDB Cluster between major versions. For example, you upgrade from 8.0 to 8.4. The new version changes server defaults, removes options, and turns off features from the earlier version. Applications and your own configuration can behave differently afterward. Prepare for it more carefully than for a [minor upgrade](update-minor-set-version.md).

You start the upgrade by changing the images in the Custom Resource. The Operator restarts the Percona XtraDB Cluster Pods one by one, so the cluster keeps serving traffic during the upgrade.

!!! important "Upgrade the Operator first"

    Run the major upgrade only after you have upgraded the Operator and the CRD to version {{ release }} and set `crVersion` in your Custom Resource to `{{ release }}`. The Operator version decides how the upgrade runs. See [Check the Operator version](#check-the-operator-version).

<!-- TODO for Anastasia: add when engineering answers. Rollback: the supported way back to 8.0 after the upgrade. Engineering question 2 in claude/k8spxc-1976-plan.md. Don't publish the page without it. -->

## Supported upgrade path

* You can upgrade from Percona XtraDB Cluster 8.0 to 8.4.
* Upgrade to the latest 8.0 release first. See the [minor version upgrade](update-minor-set-version.md).
* If your cluster runs 5.7, upgrade it to 8.0 first.

<!-- Verification: upstream PXC 8.4 upgrade guide, 2026-12-16. -->

## Prerequisites

To run a major upgrade, you need the following:

1. The Operator runs version `1.21.0` or later, and `spec.crVersion` is set to `1.21.0` or later. If either version is older, [upgrade the Operator and CRD](update-operator.md) and set `crVersion` first. Finish that upgrade and wait until the cluster is `ready` before you start the major upgrade. Don't combine the two upgrades in one change.
2. `spec.updateStrategy` is `SmartUpdate`. Use the following command to set it:

    ```bash
    kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
      --patch '{"spec": {"updateStrategy": "SmartUpdate"}}'
    ```

## Pre-upgrade checklist

Go through this checklist before you change the images.

### Check the cluster health

The cluster must be healthy before you upgrade. Check that its state is `ready`:

```bash
kubectl get pxc <cluster-name> -n <namespace>
```

All Percona XtraDB Cluster Pods must be running and ready. Fix any problem first. See [Initial troubleshooting](debug.md).

### Upgrade to the latest 8.0 release

Check the version your cluster runs:

```bash
kubectl get pxc <cluster-name> -n <namespace> -o jsonpath='{.status.pxc.version}'
```

If it isn't the latest 8.0 release, upgrade to it first. See [Upgrade to a specific version](update-minor-set-version.md).

### Make a backup and test it

Make a full backup right before the upgrade, and check that you can restore it:

1. [Make an on-demand backup](backups-ondemand.md).
2. [Restore it to a new cluster](backups-restore-to-new-cluster.md) and check your data there. Don't restore it in place over the cluster you upgrade.

### Check application users for `mysql_native_password`

Percona XtraDB Cluster 8.4 turns off the `mysql_native_password` authentication plugin by default. Users that authenticate with it can't connect after the upgrade. Applications get the `Plugin 'mysql_native_password' is not loaded` error.

1. Find the users that still use the plugin. Get the `root` password from the [`<cluster-name>-secrets` Secret](users.md#system-users) and run:

    ```bash
    kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p -e "SELECT user, host FROM mysql.user WHERE plugin = 'mysql_native_password'"
    ```

2. For each application user in the list, check that the application's client library supports `caching_sha2_password`, then switch the user to it:

    ```sql
    ALTER USER '<user>'@'<host>' IDENTIFIED WITH caching_sha2_password BY '<password>';
    ```

If you can't switch a user before the upgrade, you can turn the plugin on again in 8.4 with `mysql_native_password=ON` in the `[mysqld]` section of your [MySQL configuration](options.md). Use this only as a temporary measure: MySQL 9.0 removes the plugin. See [Native Pluggable Authentication :octicons-link-external-16:](https://dev.mysql.com/doc/refman/8.4/en/native-pluggable-authentication.html) in the MySQL documentation.

<!-- Verification: MySQL 8.4 reference manual, 2026-12-16. Open for engineering, question 3: the Operator's own system users and ProxySQL. Don't touch Operator system users in this step until engineering answers. -->

### Review your MySQL configuration

The Operator passes your configuration to the server as it is. An option that 8.4 removed stops MySQL from starting, so fix your configuration while the cluster still runs 8.0:

1. List the options you set in `pxc.configuration`, or in the `<cluster-name>-pxc` ConfigMap or Secret.
2. Compare them with the [options removed in MySQL 8.4 :octicons-link-external-16:](https://dev.mysql.com/doc/refman/8.4/en/added-deprecated-removed.html).
3. For each removed option, do one of the following:

    * If the MySQL documentation names a replacement, set the replacement instead. For example, replace `expire_logs_days` with `binlog_expire_logs_seconds`, and `default_authentication_plugin` with `authentication_policy`. Check the value format of the replacement, because it can differ.
    * If there is no replacement, remove the option.

4. Apply the changed configuration and check that the cluster is `ready` again. See [Configure MySQL options](options.md).

Several InnoDB defaults also change in 8.4. If your workload depends on the old defaults, set them explicitly. See [What is new in MySQL 8.4 since MySQL 8.0 :octicons-link-external-16:](https://dev.mysql.com/doc/refman/8.4/en/mysql-nutshell.html).

<!-- TODO for Anastasia: add the checks support recommends, after Marcos answers (questions 1 and 2 in claude/k8spxc-1976-plan.md). Add the step for encrypted clusters if engineering question 4 says one is needed. -->

### Turn off automatic upgrades

Set `upgradeOptions.apply` to `Disabled` for the time of the upgrade, so the Operator doesn't change the images on its schedule:

```bash
kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
  --patch '{"spec": {"upgradeOptions": {"apply": "Disabled"}}}'
```

If you leave `apply` on an 8.0 channel, such as `8.0-recommended`, the Operator doesn't move the cluster back to 8.0 after the upgrade. It skips the update and logs `downgrades are not supported`. See [Troubleshooting](#troubleshooting).

<!-- Verification: code-confirmed, isDowngrade in pkg/controller/pxc/version.go, main e3261d32 and later. The e2e test sets apply: Never. Open for engineering, question 5: which value to recommend after the upgrade. -->

### Plan the upgrade window

The Operator restarts the Percona XtraDB Cluster Pods one by one with [Smart Update](architecture-reconciliation.md#how-smart-update-works). It restarts the writer node last, so writes switch to another node only once. Plan the upgrade for a time with low load and avoid other changes to the cluster during it. The Operator waits while a backup is running.

<!-- Verification: code-confirmed, architecture-reconciliation.md and e2e test major-version-upgrade. -->

## Upgrade the cluster

1. Check that `updateStrategy` is `SmartUpdate`, the default:

    ```bash
    kubectl get pxc <cluster-name> -n <namespace> -o jsonpath='{.spec.updateStrategy}'
    ```

    With `RollingUpdate` or `OnDelete`, you control the order of the restarts yourself. See [Manual upgrade](update_manually.md).

2. Change the Percona XtraDB Cluster and backup images to the 8.4 versions:

    ```bash
    kubectl patch pxc <cluster-name> -n <namespace> --type=merge --patch '{
       "spec": {
           "pxc": { "image": "percona/percona-xtradb-cluster:{{ pxc84recommended }}" },
           "backup": { "image": "percona/percona-xtrabackup:{{ pxb84recommended }}" }
       }}'
    ```

    Find the image versions in the [list of certified images](images.md).

3. Watch the Pods restart one by one:

    ```bash
    kubectl get pods -n <namespace> -l app.kubernetes.io/component=pxc -w
    ```

    When a node starts on 8.4 for the first time, it prepares its data for the new version before it joins the cluster as follows:

    * Replaces the `binlog_utils_udf` functions with the `component_binlog_utils_udf` component, which point-in-time recovery uses
    * Installs the `component_audit_log_filter` component
    * Refreshes the privileges of the `root` and `operator` users, so they get the privileges new in 8.4

    The node does this on a temporary server that doesn't replicate, so nodes that still run 8.0 aren't affected.

<!-- Verification: code-confirmed, _do_major_upgrade_84 in build/pxc-entrypoint.sh (main 038bfe33a and later) and the e2e test major-version-upgrade, which patches only pxc.image and backup.image. -->

## Verify the upgrade

1. Check that the cluster state is `ready`:

    ```bash
    kubectl get pxc <cluster-name> -n <namespace>
    ```

2. Check the version on every node:

    ```bash
    kubectl get pxc <cluster-name> -n <namespace> -o jsonpath='{.status.pxc.version}'
    kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p -e "SELECT @@version"
    ```

    Repeat the second command for each Pod.

3. Check that your applications connect and read their data.

4. If you use point-in-time recovery, check that binary log collection runs again:

    ```bash
    kubectl logs deployment/<cluster-name>-pitr -n <namespace> --tail=20
    ```

## Post-upgrade steps

1. Make a new full backup on 8.4. See [Make an on-demand backup](backups-ondemand.md).

2. Set `upgradeOptions.apply` back to the value you need. See [Automatic minor upgrades](update-automatic.md).

<!-- Verification: code-confirmed from the e2e test major-version-upgrade: version check, data check, binlog collection, backup and PITR restore on 8.4. Not live-tested by docs. -->

## Troubleshooting

### Applications can't connect after the upgrade

**Symptom.** Applications fail to connect with the `Plugin 'mysql_native_password' is not loaded` error.

**Cause.** The application user authenticates with `mysql_native_password`, which Percona XtraDB Cluster 8.4 turns off by default.

**Fix.**

1. Switch the user to `caching_sha2_password`. See [Check application users for `mysql_native_password`](#check-application-users-for-mysql_native_password).
2. If you can't switch it now, add `mysql_native_password=ON` to the `[mysqld]` section of your [MySQL configuration](options.md). The Pods restart to apply it.

### The Operator logs "downgrades are not supported"

**Symptom.** The Operator log contains `skipping version update: version service returned an older PXC version and downgrades are not supported`.

**Cause.** `upgradeOptions.apply` points to an 8.0 channel, such as `8.0-recommended`, but the cluster runs 8.4. The Operator doesn't downgrade the cluster and keeps the 8.4 images.

**Fix.** Set `upgradeOptions.apply` to a value that matches 8.4, or to `Disabled`. See [Automatic minor upgrades](update-automatic.md).

## See also

* [Automatic minor upgrades](update-automatic.md): keep the cluster on the latest 8.4 release.
* [Make an on-demand backup](backups-ondemand.md): back up the cluster on its new version.
