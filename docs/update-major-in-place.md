---
title: Major upgrade in place
description: Upgrade Percona XtraDB Cluster to a new major version in place. The Operator restarts the Pods on the new version one by one.
keywords: [major upgrade, in-place upgrade, Smart Update, 8.0 to 8.4, mixed versions, rollback]
---

# Major upgrade in place

In this method, you change the images of your current cluster to the new major version. The Operator restarts the Pods one by one, so the cluster runs mixed versions until all Pods are upgraded. The only way back is to restore a backup taken before the upgrade. Use this method when you can't run a second cluster. To compare it with an upgrade through a new cluster, see [Choose an upgrade method](update-major.md#choose-an-upgrade-method).

The steps on this page use the upgrade from 8.0 to 8.4.

## Before you start

1. Complete the pre-upgrade checklist first. 

    Don't start the upgrade until you have completed every item of the [pre-upgrade checklist](update-major-checklist.md). It includes the backup that is your only way back to the previous version.

2. Ensure the `spec.updateStrategy` is `SmartUpdate`. Use the following command to set it:

    ```bash
    kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
      --patch '{"spec": {"updateStrategy": "SmartUpdate"}}'
    ```

    [Smart Update](architecture-reconciliation.md#how-smart-update-works) restarts the writer node last, so the writer stays on the previous version while the cluster runs mixed versions. `RollingUpdate` may restart the writer first, so don't use it for a major upgrade.

## Upgrade the cluster

1. Pause the backups. The cluster must not run backups or restores while it runs mixed versions.

    1. Wait until running backups finish. Check that no backup has the `Running` state:

        ```bash
        kubectl get pxc-backup -n <namespace>
        ```

    2. If you use point-in-time recovery, turn it off:

        ```bash
        kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
          --patch '{"spec":{"backup":{"pitr":{"enabled":false}}}}'
        ```

    3. If you use scheduled backups, save the schedule to a file and remove it from the Custom Resource. There is no option to pause a schedule:

        ```bash
        kubectl get pxc <cluster-name> -n <namespace> -o jsonpath='{.spec.backup.schedule}' > backup-schedule.json
        kubectl patch pxc <cluster-name> -n <namespace> --type=json \
          -p='[{"op":"remove","path":"/spec/backup/schedule"}]'
        ```

    <!-- Verification: code-confirmed, no suspend field in PXCScheduledBackupSchedule; pitr.enabled in PITRSpec. Commands NOT live-tested. -->

2. Change the Percona XtraDB Cluster and backup images to the 8.4 versions in one change. XtraBackup 8.4 backs up only 8.4, and XtraBackup 8.0 can't back up 8.4, so both images must change together:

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

    The Operator waits for each node to rejoin the cluster and sync before it restarts the next one. When a node starts on 8.4 for the first time, it prepares its data for the new version before it joins the cluster as follows:

    * Replaces the `binlog_utils_udf` functions with the `component_binlog_utils_udf` component, which point-in-time recovery uses
    * Installs the `component_audit_log_filter` component
    * Refreshes the privileges of the `root` and `operator` users, so they get the privileges new in 8.4

    The node does this on a temporary server that doesn't replicate, so nodes that still run 8.0 aren't affected.

<!-- Verification: code-confirmed, _do_major_upgrade_84 in build/pxc-entrypoint.sh (main 038bfe33a and later) and the e2e test major-version-upgrade, which patches only pxc.image and backup.image. -->

### While the cluster runs mixed versions

Until all nodes run 8.4, follow these rules:

* Send all writes through HAProxy or ProxySQL. The Operator keeps the writer on 8.0 only for traffic that goes through the proxy. A write sent directly to an upgraded node can make the cluster evict a node. Connect applications to the `<cluster-name>-haproxy` or `<cluster-name>-proxysql` Service, not to the database Pods or their Services. See [Services and ports](services.md).
* Send DDL statements through the proxy too. Some DDL statements succeed on 8.4 but fail on 8.0. The cluster then evicts the 8.0 nodes. Run schema changes and migration scripts against the same proxy Service, not from a shell in a database Pod.
* Send reads to any node.
* Don't run backups or restores.
* Don't scale the cluster.

<!-- Verification: Mayank's engineering page; DDL rule from the upstream PXC upgrade draft (KH) and Marco Tusa's plan. -->

## Verify the upgrade

{% include 'assets/fragments/update-major-verify.txt' %}

## After the upgrade

1. Make a new full backup on 8.4. Backups taken before the upgrade are in the 8.0 format. See [Make an on-demand backup](backups-ondemand.md).

2. If you use point-in-time recovery, turn it on again:

    ```bash
    kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
      --patch '{"spec":{"backup":{"pitr":{"enabled":true}}}}'
    ```

    Check that binary log collection runs:

    ```bash
    kubectl logs deployment/<cluster-name>-pitr -n <namespace> --tail=20
    ```

3. If you use scheduled backups, add the saved schedule back:

    ```bash
    kubectl patch pxc <cluster-name> -n <namespace> --type=merge \
      --patch "{\"spec\":{\"backup\":{\"schedule\":$(cat backup-schedule.json)}}}"
    ```

4. Set `upgradeOptions.apply` to an 8.4 channel, such as `8.4-recommended`, if you use automatic upgrades. See [Automatic minor upgrades](update-automatic.md).

<!-- Verification: order (full backup, then PITR, then schedules) is reasoning, NOT live-tested. Commands NOT live-tested. `8.4-recommended` is not confirmed in the version service; update-automatic.md lists only 8.0 and 5.7 channels. Confirm the value in the test. -->

## Roll back

Changing `pxc.image` back to an 8.0 image isn't supported. Once a node starts on 8.4, its data directory is upgraded, and 8.0 can't start on it.

To go back to 8.0, restore the backup you took on 8.0 before the upgrade to a new cluster that runs 8.0. Then point your application to that cluster. You lose everything written to the cluster after that backup.

<!-- QA: the docs review (2026-12-22) suggests that writes after the backup aren't necessarily lost: if point-in-time recovery ran on 8.4, replay its binary logs on the restored 8.0 cluster, as long as no 8.4-only features were used. NOT tested. Open points: this page turns PITR off during the upgrade, so binary logs from the upgrade window may be missing; whether 8.0 applies binary logs written by 8.4; whether the Operator's PITR restore accepts binary logs from another cluster's storage. Change the sentence only after QA confirms. -->

<!-- Verification: Mayank's engineering page, Rollback section; agreed by Marco Tusa's plan and the upstream PXC upgrade draft. -->

## Troubleshooting

{% include 'assets/fragments/update-major-troubleshooting.txt' %}

## See also

* [Smart Update](architecture-reconciliation.md#how-smart-update-works) to learn how the Operator restarts the Pods.
* [Upgrade with a new cluster](update-major-new-cluster.md) for the recommended upgrade method.
