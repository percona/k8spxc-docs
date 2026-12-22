---
title: Major upgrade with a new cluster
description: Upgrade Percona XtraDB Cluster to a new major version by creating a new cluster that replicates from the current one, then switching your application to it.
keywords: [major upgrade, new cluster, cross-site replication, switchover, 8.0 to 8.4, rollback]
---

# Major upgrade with a new cluster

In this method, you create a cluster on the new major version and restore a backup of your current cluster to it. The new cluster then replicates the changes from your current cluster. When it has caught up, you switch your application to it. Your current cluster stays untouched until the switch, so you can switch back if something goes wrong. This is the recommended method. To compare it with an in-place upgrade, see [Choose an upgrade method](update-major.md#choose-an-upgrade-method).

Your current cluster is the source of the replication, and the new cluster is the replica. After the switch, you can reverse the direction, so that your current cluster stays up to date as a way back. The steps on this page use the upgrade from 8.0 to 8.4.

## Before you start

!!! warning "Complete the pre-upgrade checklist first"

    Don't start the upgrade until you have completed **every item** of the [pre-upgrade checklist](update-major-checklist.md). It includes the backup that you restore to the new cluster.

You also need the following:

* Resources for a second cluster of the same size, for as long as you keep both clusters. The new cluster can run in the same namespace, in another namespace or in another Kubernetes cluster. See [Choose where to restore a backup](update-major-checklist.md#choose-where-to-restore-a-backup).
* Network access between the clusters in both directions. The new cluster replicates from the current one, and after the switch the current cluster can replicate from the new one.
* `log_replica_updates` turned on for every node of both clusters. Replication between the clusters uses binary logs, and this option makes each node write the changes it receives through Galera to its own binary log. It's on by default. Don't turn it off.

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

3. Restore the backup of the 8.0 cluster to the new cluster. See [Choose where to restore a backup](update-major-checklist.md#choose-where-to-restore-a-backup). On the first start, 8.4 upgrades the restored data.

    After the restore, the Operator sets the system users of the new cluster to the passwords in its own Secret. Replication needs the same password for the `replication` user in both clusters. Check that the passwords match:

    ```bash
    SOURCE_REPL=$(kubectl get secret <cluster-name>-secrets -n <namespace> -o jsonpath='{.data.replication}')
    NEW_REPL=$(kubectl get secret <new-cluster-name>-secrets -n <new-namespace> -o jsonpath='{.data.replication}')
    [ "$SOURCE_REPL" = "$NEW_REPL" ] && echo "Passwords match" || echo "Passwords differ"
    ```

    If the passwords differ, copy the password of the 8.0 cluster to the Secret of the new cluster:

    ```bash
    kubectl patch secret <new-cluster-name>-secrets -n <new-namespace> --type=merge \
      -p "{\"data\":{\"replication\":\"$SOURCE_REPL\"}}"
    ```

    The Operator changes the password of the `replication` user in the new cluster. Wait until the cluster status is `ready`. The Secret names come from `spec.secretsName`. See [System user for replication](replication.md#system-user-for-replication).

    <!-- Verification: Operator applies a changed replication password from the Secret, including channel passwords (handleReplicationUser, handleReplicaPasswordChange in pkg/controller/pxc/users.go and replication.go): code-confirmed. Restore resets system users to the target cluster's Secret: backups-restore-side-cluster.md. Commands NOT live-tested. -->

4. Configure the new cluster as a replica of the 8.0 cluster. Follow [Configuring cross-site replication on Replica instances](replication.md#configuring-cross-site-replication-on-replica-instances). 

    Check that replication runs. Save the `root` password of the new cluster, then show the replication status on one of its nodes:

    ```bash
    NEW_ROOT_PASSWORD=$(kubectl get secret <new-cluster-name>-secrets -n <new-namespace> -o jsonpath='{.data.root}' | base64 --decode)
    kubectl exec <new-cluster-name>-pxc-0 -c pxc -n <new-namespace> -- \
      mysql -uroot -p"$NEW_ROOT_PASSWORD" -e "SHOW REPLICA STATUS\G"
    ```

    Replication runs when `Replica_IO_Running` and `Replica_SQL_Running` are `Yes`. Wait until `Seconds_Behind_Source` is close to `0`.

5. Test the new cluster with your application's workload. See [Rehearse the upgrade on a test cluster](update-major-checklist.md#rehearse-the-upgrade-on-a-test-cluster).

6. Switch your application to the new cluster:

    1. Stop the application writes to the 8.0 cluster. Scale your application down to zero replicas. If your application runs outside Kubernetes, stop it with its own tools:

        ```bash
        kubectl scale deployment <app-deployment> -n <app-namespace> --replicas=0
        ```

        Don't set `read_only` on the 8.0 cluster instead. The Operator turns read-only mode off again on every cluster that isn't a replica.

        Check that the writes have stopped. Run the following command twice, a minute apart. The writes have stopped when the output doesn't change:

        ```bash
        kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
          mysql -uroot -p"$ROOT_PASSWORD" -N -e "SELECT @@GLOBAL.gtid_executed;"
        ```

        <!-- Verification: checkReadonlyStatus (pkg/controller/pxc/replication.go, main 7cacb466d) runs on every reconcile of a ready cluster and calls DisableReadonly on every Pod when the first channel is not a replica or there are no channels: code-confirmed. Scale-down and the GTID check NOT live-tested. Alternatives considered and rejected: ALTER USER ... ACCOUNT LOCK (replicates to the new cluster through the binary log, so the accounts stay locked there), scaling HAProxy/ProxySQL to 0 (needs unsafeFlags.proxySize; applications that connect to the PXC Service directly keep writing), FLUSH TABLES WITH READ LOCK (released when the kubectl exec session ends). -->

    2. Check that the new cluster has applied all changes. Save the set of transactions applied on the 8.0 cluster, then compare it with the new cluster. `ROOT_PASSWORD` holds the `root` password of the 8.0 cluster, see [Save the root password](update-major-checklist.md#save-the-root-password):

        ```bash
        SOURCE_GTIDS=$(kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
          mysql -uroot -p"$ROOT_PASSWORD" -N -e "SELECT @@GLOBAL.gtid_executed;")
        kubectl exec <new-cluster-name>-pxc-0 -c pxc -n <new-namespace> -- \
          mysql -uroot -p"$NEW_ROOT_PASSWORD" -N -e "SELECT GTID_SUBSET('$SOURCE_GTIDS', @@GLOBAL.gtid_executed);"
        ```

        The result `1` means the new cluster has caught up. If the result is `0`, wait and run the second command again.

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

8. Keep a way back: make the 8.0 cluster a replica of the new cluster.

    !!! warning "Don't use features that only the new version has"

        While the 8.0 cluster replicates from the new cluster, don't use features that 8.0 doesn't have, such as new SQL syntax or DDL statements that 8.0 doesn't accept. They break the replication to the 8.0 cluster, and you lose the way back.

    1. Expose the Pods of the new cluster, so that the 8.0 cluster can connect to them. See [Configuring cross-site replication on Source instances](replication.md#configuring-cross-site-replication-on-source-instances).

    2. Replace the source channel of the 8.0 cluster with a channel that replicates from the new cluster. Replace `<new-cluster-host>` with the address of an exposed Pod of the new cluster:

        ```bash
        kubectl patch pxc <cluster-name> -n <namespace> --type=merge --patch '{
          "spec": {"pxc": {"replicationChannels": [
            {"name": "fallback", "isSource": false,
             "sourcesList": [{"host": "<new-cluster-host>", "port": 3306, "weight": 100}]}
          ]}}}'
        ```

        The Operator turns on read-only mode on the 8.0 cluster. Add more hosts to `sourcesList` so that replication can fail over to another Pod of the new cluster.

    3. Also block writes by users with the `SUPER` or `CONNECTION_ADMIN` privilege, such as `root`. The read-only mode doesn't stop them. Turn on `super_read_only` on every node of the 8.0 cluster:

        ```bash
        for pod in $(kubectl get pods -n <namespace> -l app.kubernetes.io/instance=<cluster-name>,app.kubernetes.io/component=pxc -o name); do
          kubectl exec "$pod" -c pxc -n <namespace> -- mysql -uroot -p"$ROOT_PASSWORD" -e "SET GLOBAL super_read_only=1;"
        done
        ```

        The setting resets when a Pod restarts. Run it again after a restart.

    Keep the 8.0 cluster for as long as you want to be able to switch back. See [Roll back](#roll-back).

    <!-- QA: steps 8.1 to 8.3 NOT tested. Replication from 8.4 to 8.0: suggested by the docs review (2026-12-22) and by support (Marcos); the Operator code has no version check; Mayank's engineering page says it isn't possible; the MySQL manual calls newer-to-older replication generally unsupported, with row-based replication working when no DDL depends on features the replica lacks. Operator read-only handling code-confirmed: checkReadonlyStatus in pkg/controller/pxc/replication.go sets READ_ONLY=1 on replicas and READ_ONLY=0 on clusters that aren't replicas. Verify before publishing. -->

<!-- Verification: steps 1 to 7 from Mayank's engineering page. NOT live-tested: seeding with the 8.0 XtraBackup image, the two-patch promotion, the backup image switch. -->

## Verify the upgrade

Run these checks on the new cluster. Use its name and namespace, and set `ROOT_PASSWORD` to its `root` password, `$NEW_ROOT_PASSWORD`.

{% include 'assets/fragments/update-major-verify.txt' %}

## After the upgrade

1. Make a new full backup of the new cluster. Backups taken before the upgrade are in the 8.0 format. See [Make an on-demand backup](backups-ondemand.md).

2. Configure point-in-time recovery and scheduled backups on the new cluster, if you use them. See [Point-in-time recovery (PITR)](backups-pitr.md) and [Making scheduled backups](backups-scheduled.md).

3. Set `upgradeOptions.apply` to an 8.4 channel, such as `8.4-recommended`, if you use automatic upgrades. See [Automatic minor upgrades](update-automatic.md).

4. When you no longer need a way back, delete the 8.0 cluster. Then you can use the features of the new version.

## Roll back

Don't change `pxc.image` of the new cluster back to an 8.0 image. This isn't supported: its data directory is already upgraded, and 8.0 can't start on it.

How you switch back depends on whether the 8.0 cluster replicates from the new cluster:

* **The 8.0 cluster replicates from the new cluster.** Stop the application writes to the new cluster and check that the 8.0 cluster has caught up, as in step 6. Then promote the 8.0 cluster: remove its replication channel and make it a source, as in step 6, and turn off `super_read_only` if you set it. Point your application to the 8.0 cluster. Nothing written to the new cluster is lost.
* **The 8.0 cluster doesn't replicate from the new cluster.** Point your application back to the 8.0 cluster. Everything written to the new cluster after the switch is lost.

If you roll back before the switch, delete the new cluster: the 8.0 cluster hasn't changed.

<!-- QA: rollback through replication from 8.4 to 8.0 NOT tested; see the comment in step 8. -->

## Troubleshooting

{% include 'assets/fragments/update-major-troubleshooting.txt' %}

## See also

* [Set up cross-site replication](replication.md) to learn the replication options that this method uses.
* [Upgrade in place](update-major-in-place.md) for the other upgrade method.
