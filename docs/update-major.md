---
title: Major upgrade of Percona XtraDB Cluster
description: Learn how a major upgrade of Percona XtraDB Cluster works with the Operator, which versions you can upgrade between, and which upgrade method to choose.
keywords: [major upgrade, major version, 8.0 to 8.4, Percona XtraDB Cluster, upgrade method, cross-site replication, in-place upgrade]
---

# Major upgrade of Percona XtraDB Cluster

A major upgrade moves Percona XtraDB Cluster between major versions, for example from 8.0 to 8.4. The new version changes server defaults, removes options, and turns off features from the earlier version. Applications and your own configuration can behave differently afterward. Prepare for it more carefully than for a [minor upgrade](update-minor-set-version.md).

The examples in this guide use the upgrade from 8.0 to 8.4. [Supported upgrade paths](#supported-upgrade-paths) lists the versions you can upgrade between.

!!! important

    A major upgrade can't be undone in place. Once a node starts a new major version, its data can't be used by the previous again. Read this page fully before you start.

!!! warning "Upgrade the Operator and CRD first"

    The major upgrade needs the Operator and `spec.crVersion` at version `1.21.0` or later. If either is older, [upgrade the Operator and CRD](update-operator.md) and set `crVersion` first. Don't combine the two upgrades in one change. See the [prerequisites in the pre-upgrade checklist](update-major-checklist.md#prerequisites).

## Supported upgrade paths

| From | To | Supported |
| ---- | -- | --------- |
| 8.0 | 8.4 | Yes |
| 5.7 | 8.4 | No. Upgrade to 8.0 first |
| 8.4 | 8.0 | No. There is no downgrade |

A node that runs the previous major version can't rejoin a cluster that runs the new one.

## Choose an upgrade method

You can upgrade in two ways:

* **Method 1: new cluster with replication (Recommended)** You create a cluster on the new version and restore a backup of your current cluster to it. The new cluster then replicates the changes from the current cluster until you switch your application to it. See [Upgrade with a new cluster](update-major-new-cluster.md).
* **Method 2: upgrade in place** The Operator restarts the Pods of your current cluster on the new version one by one. See [Upgrade in place](update-major-in-place.md).

The following table explains when to use each method.

| | Method 1: new cluster with replication | Method 2: upgrade in place |
| - | ------------------------------------- | ------------------------- |
| Use it when | You run production workloads and can run a second cluster for a while. This is the recommended method. | You can't run a second cluster, or Method 1 isn't practical for your setup. |
| Pros | The current cluster stays untouched until you switch. The cluster never runs mixed versions. You can test the new cluster before you switch. You can switch back quickly. | No second cluster is needed. The application keeps the same endpoint. |
| Cons | You need resources for a second cluster and must set up replication between the clusters. Application writes stop for a short time during the switch. If you switch back, you lose everything written to the new cluster. | The cluster runs mixed versions during the upgrade, with limits on writes and backups. The only way back is to restore a backup taken before the upgrade, so you lose the changes made after that backup. This method carries more risk. |

## Next steps

Both methods start with the same preparation. Complete the pre-upgrade checklist before you start either method.

[Pre-upgrade checklist](update-major-checklist.md){.md-button}

## See also

* [Upgrade the Operator and CRD](update-operator.md) to meet the version prerequisite.
* [Upgrade checklist for 8.4 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/upgrade-checklist-8.4.html) in the Percona Server for MySQL documentation for the changes in 8.4.
