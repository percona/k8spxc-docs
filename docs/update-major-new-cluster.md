---
title: Major upgrade with a new cluster
description: Upgrade Percona XtraDB Cluster to a new major version by creating a new cluster that replicates from the current one, then switching your application to it.
keywords: [major upgrade, new cluster, cross-site replication, switchover, 8.0 to 8.4, rollback]
---

# Major upgrade with a new cluster

In this method, you create a cluster on the new major version and restore a backup of your current cluster to it. The new cluster then replicates the changes from your current cluster. When it has caught up, you switch your application to it. Your current cluster stays untouched until the switch, so you can switch back if something goes wrong. This is the recommended method. To compare it with an in-place upgrade, see [Choose an upgrade method](update-major.md#choose-an-upgrade-method).

Your current cluster is the source of the replication, and the new cluster is the replica. See [Set up cross-site replication](replication.md) for how replication between two clusters works. The steps on this page use the upgrade from 8.0 to 8.4.

## Before you start

!!! warning "Complete the pre-upgrade checklist first"

    Don't start the upgrade until you have completed **every item** of the [pre-upgrade checklist](update-major-checklist.md). It includes the backup that you restore to the new cluster.

You also need the following:

* Resources for a second cluster of the same size, for as long as you keep both clusters.
* Network access from the new cluster to the current cluster, so that the new cluster can replicate from it. See [Set up cross-site replication](replication.md).

## Upgrade the cluster

1. Configure the 8.0 cluster as a source. Follow [Configuring cross-site replication on Source instances](replication.md#configuring-cross-site-replication-on-source-instances).

2. Create the new cluster on 8.4. Set the following images in its Custom Resource:

    ```yaml
    spec:
      pxc:
        image: percona/percona-xtradb-cluster:{{ pxc84recommended }}
      backup:
        image: percona/percona-xtrabackup:{{ pxb80recommended }}
    ```

    The backup image is the 8.0 one on purpose. The new cluster must restore a backup taken on 8.0, and XtraBackup 8.4 can't restore an 8.0 backup. You switch to the 8.4 backup image later.

    Use the same password for the `replication` system user in both clusters. See [System user for replication](replication.md#system-user-for-replication).

3. Restore the backup of the 8.0 cluster to the new cluster. See [Restore to a new Kubernetes-based environment](backups-restore-to-new-cluster.md). On the first start, 8.4 upgrades the restored data.

4. Configure the new cluster as a replica of the 8.0 cluster. Follow [Configuring cross-site replication on Replica instances](replication.md#configuring-cross-site-replication-on-replica-instances). Wait until the replica has caught up. Replication from an 8.0 source to an 8.4 replica is supported.

5. Test the new cluster with your application's workload. See [Test your workload on the new version](update-major-checklist.md#test-your-workload-on-the-new-version).

6. Switch your application to the new cluster:

    1. Stop the application writes to the 8.0 cluster. Don't set `read_only` on the clusters yourself: the Operator manages it.

    2. Check that the new cluster has applied all changes. On the 8.0 cluster, get the set of applied transactions:

        ```sql
        SELECT @@GLOBAL.gtid_executed;
        ```

        On the new cluster, run the following statement. Replace `<source_gtid_set>` with the output of the previous statement:

        ```sql
        SELECT GTID_SUBSET('<source_gtid_set>', @@GLOBAL.gtid_executed);
        ```

        The result `1` means the new cluster has caught up. If the result is `0`, wait and run the statement again.

    3. Promote the new cluster. Remove its replication channel and make it a source:

        ```bash
        kubectl patch pxc <new-cluster-name> -n <new-namespace> --type=json \
          -p='[{"op":"remove","path":"/spec/pxc/replicationChannels/0"}]'
        kubectl patch pxc <new-cluster-name> -n <new-namespace> --type=merge \
          --patch '{"spec":{"pxc":{"replicationChannels":[{"name":"promoted","isSource":true}]}}}'
        ```

        The Operator turns off read-only mode on the promoted cluster.

    4. Point your application to the new cluster.

7. Switch the new cluster to the 8.4 backup image. XtraBackup 8.0 can't back up an 8.4 server:

    ```bash
    kubectl patch pxc <new-cluster-name> -n <new-namespace> --type=merge \
      --patch '{"spec":{"backup":{"image":"percona/percona-xtrabackup:{{ pxb84recommended }}"}}}'
    ```

8. Keep the 8.0 cluster running, and don't write to it, for as long as you want to be able to switch back. The 8.4 cluster can't replicate back to it. See [Roll back](#roll-back).

<!-- Verification: steps from Mayank's engineering page. NOT live-tested: seeding with the 8.0 XtraBackup image, the two-patch promotion, the backup image switch. Test before publishing. -->

## Verify the upgrade

Run these checks on the new cluster.

{% include 'assets/fragments/update-major-verify.txt' %}

## After the upgrade

1. Make a new full backup of the new cluster. Backups taken before the upgrade are in the 8.0 format. See [Make an on-demand backup](backups-ondemand.md).

2. Configure point-in-time recovery and scheduled backups on the new cluster, if you use them. See [Point-in-time recovery (PITR)](backups-pitr.md) and [Making scheduled backups](backups-scheduled.md).

3. Set `upgradeOptions.apply` to an 8.4 channel, such as `8.4-recommended`, if you use automatic upgrades. See [Automatic minor upgrades](update-automatic.md).

<!-- Verification: `8.4-recommended` is not confirmed in the version service; update-automatic.md lists only 8.0 and 5.7 channels. Confirm the value in the test. -->

## Roll back

Point your application back to the 8.0 cluster. Everything written to the 8.4 cluster after the switch is lost, because the 8.4 cluster can't replicate back to 8.0.

This works only while you keep the 8.0 cluster. If you roll back before the switch, delete the new cluster: the 8.0 cluster hasn't changed.

Don't change `pxc.image` of the new cluster back to an 8.0 image. This isn't supported: its data directory is already upgraded, and 8.0 can't start on it.


## Troubleshooting

{% include 'assets/fragments/update-major-troubleshooting.txt' %}

## See also

* [Set up cross-site replication](replication.md) to learn the replication options that this method uses.
* [Restore to a new Kubernetes-based environment](backups-restore-to-new-cluster.md) for the restore options of the new cluster.
* [Upgrade in place](update-major-in-place.md) for the other upgrade method.
