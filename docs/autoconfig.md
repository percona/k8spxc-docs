---
title: Automatic configuration tuning
description: Automatic calculation of MySQL and Galera settings for Percona XtraDB Cluster from the Pod CPU, memory and your workload profile.
keywords: [autoConfig, automatic tuning, my.cnf, innodb_buffer_pool_size, galera, wsrep, resources]
---

# Automatic configuration tuning

!!! note "Version added: [1.21.0](ReleaseNotes/Kubernetes-Operator-for-PXC-RN1.21.0.md)"

The Operator can calculate a full MySQL configuration for Percona XtraDB Cluster, in addition to `innodb_buffer_pool_size` and `max_connections`. The calculation is based on the CPU and memory you allocate to the Percona XtraDB Cluster container, the workload you run, and the MySQL version. You set the resources, and the Operator sizes the database settings to match them. When the resources change, the Operator recalculates the settings.

Automatic configuration tuning gives you:

* A cluster tuned to its actual resources and workload from the start, without working out values for dozens of options yourself
* Galera settings that match the cluster size, such as the write-set cache (`gcache`), the number of applier threads and flow control
* Settings that follow your changes: when you change `pxc.resources` or the workload profile, the Operator recalculates the configuration
* Fewer restarts: the Operator applies options that MySQL can change at runtime without restarting the Pods

The Operator uses the [mysqloperatorcalculator :octicons-link-external-16:](https://github.com/Tusamarco/mysqloperatorcalculator) library to calculate these settings. It sets `[mysqld]` options only. Container resources, probe timings and storage size stay under your control.

## Availability

Automatic configuration tuning is an opt-in feature. It is disabled by default and works for clusters with `spec.crVersion` set to `1.21.0` or later in the Custom Resource. The Operator turns it on only when you set `pxc.autoConfig.enabled` to `true`.

### Supported Percona XtraDB Cluster versions

The Operator can calculate the configuration for these Percona XtraDB Cluster versions:

* 8.4.x, all patch releases
* 8.0.46 and later

For Percona XtraDB Cluster 8.0.45 and earlier and for 5.7, the Operator falls back to [tuning only the buffer pool and `max_connections`](options.md#auto-tuning-mysql-options). See [AutoConfigFallback warning](#autoconfigfallback-warning).

## Before you start

* Check that your cluster runs a [supported Percona XtraDB Cluster version](#supported-percona-xtradb-cluster-versions) and that `spec.crVersion` is `1.21.0` or later.
* Check your own MySQL configuration in `pxc.configuration` or in the `<cluster-name>-pxc` ConfigMap or Secret. If it sets an option that the Operator calculates, the Operator doesn't calculate the configuration. See [Automatic vs user-provided MySQL configuration](#automatic-vs-user-provided-mysql-configuration).

## Turn on automatic configuration tuning

!!! important 

    If `pxc.configuration` sets any option that the Operator calculates or you have these settings in the `<cluster-name>-pxc` ConfigMap or Secret, the Operator doesn't calculate the configuration, even when automatic configuration tuning is turned on. It uses your options, tunes only `innodb_buffer_pool_size` and `max_connections`, and records the `AutoConfigFallback` warning. This includes any `wsrep_provider_options` line.

    Options that the Operator doesn't calculate don't affect the calculation. To keep the calculation, remove the calculated options from your configuration first. See [Automatic vs user-provided MySQL configuration](#automatic-vs-user-provided-mysql-configuration).

Configure the `spec.pxc.autoConfig` subsection in the Custom Resource:

* Set `enabled` to `true`.
* Set the workload profile in `loadType`. See [Choose a workload profile](#choose-a-workload-profile) to understand which one you need.
* Set `version` to the version of your Percona XtraDB Cluster image, in the `<major>.<minor>.<patch>` format.
* Set both CPU and memory in `pxc.resources`, in `requests` or `limits`. CPU must be greater than 0, and memory must be at least 12Mi.

When `enabled` is `true`, Kubernetes rejects the Custom Resource if `version`, the CPU or the memory is missing.

```yaml
spec:
  pxc:
    autoConfig:
      enabled: true
      loadType: someWrites
      version: {{ pxc84recommended.split('-')[0] }}   # the version of your Percona XtraDB Cluster image
    resources:
      requests:
        cpu: "2"
        memory: 4Gi
      limits:
        cpu: "4"
        memory: 8Gi
```

Apply the Custom Resource:

```bash
kubectl apply -f deploy/cr.yaml -n <namespace>
```

See the [Custom Resource reference](operator.md#pxcautoconfigenabled) for the field descriptions.

### Choose a workload profile

`loadType` tells the Operator how to balance read-oriented and write-oriented settings. It also sets the `wsrep_sync_wait` option, which controls whether reads wait for the node to apply the latest writes from the other nodes:

| `loadType` | Approximate read/write mix | Choose this when | `wsrep_sync_wait` |
| --- | --- | --- | --- |
| `mostlyReads` | ~95% reads | Reporting, blogs or other workloads that rarely write | `0` |
| `someWrites` (default) | ~80% reads | A typical read-dominated application, such as e-commerce or light OLTP | `3` |
| `equalReadsWrites` | ~50/50 | Mixed analytics or heavy OLTP | `3` |
| `heavyWrites` | Write-dominated | Log ingestion, event streams or high-frequency inserts | `0` |

!!! note "Read consistency with `someWrites` and `equalReadsWrites`"

    Galera replicates a transaction to all nodes when it commits, but each node applies it a moment later. With `wsrep_sync_wait` set to `0`, the server default, a read on one node can return data that is slightly behind a write made on another node.

    With `wsrep_sync_wait` set to `3`, `SELECT`, `UPDATE` and `DELETE` statements wait until the node has applied all writes it has received. Applications that read through any node see their own writes, but these statements take longer, especially under a heavy write load. See [wsrep_sync_wait :octicons-link-external-16:](https://docs.percona.com/percona-xtradb-cluster/8.4/wsrep-system-index.html#wsrep_sync_wait) in the Percona XtraDB Cluster documentation.

## Understand how the calculation works

When automatic configuration tuning is turned on, the Operator calculates the configuration on every reconcile from these inputs:

| Input | Source |
| --- | --- |
| CPU and memory | `pxc.resources`. When both `limits` and `requests` are set, the Operator uses `limits`. |
| Workload profile | `pxc.autoConfig.loadType`. See [Choose a workload profile](#choose-a-workload-profile). |
| Server version | `pxc.autoConfig.version`. It selects which options the Operator sets. See [Keep the version in sync](#keep-the-version-in-sync). |
| Data volume size | The smallest Percona XtraDB Cluster data volume. See [Storage check](#storage-check). |

The Operator writes the result to the `auto-<cluster-name>-pxc` ConfigMap. It updates the ConfigMap only when the result changes, so a cluster with unchanged inputs keeps running as it is.

### Keep the version in sync

`pxc.autoConfig.version` tells the Operator which server version to calculate the configuration for. It doesn't change which image is deployed.

The Operator compares the major and minor version, such as `8.4`, with the version the cluster runs. If they differ, the Operator keeps the current configuration and records the `AutoConfigVersionMismatch` warning. The patch version selects which options the Operator includes, because some options exist only in later releases.

Update `pxc.autoConfig.version` whenever you change `pxc.image`, in the same change.

### Storage check

MySQL preallocates the redo log on disk, and Galera preallocates the write-set cache (gcache). Both grow with the memory in `pxc.resources`. Before the Operator applies a configuration, it checks that the redo log and the gcache together take no more than 25% of the data volume.

The Operator uses the capacity of the smallest existing Percona XtraDB Cluster data volume. When no PersistentVolumeClaims exist yet, it uses the storage size in `pxc.volumeSpec`. For an `emptyDir` volume, it uses `sizeLimit`. When the size can't be determined, for example for a `hostPath` volume, the Operator skips this check.

If the check fails, the Operator keeps the current configuration and records the `AutoConfigInsufficientStorage` warning. See [AutoConfigInsufficientStorage warning](#autoconfiginsufficientstorage-warning).

### Automatic vs user-provided MySQL configuration

You can add your own options in `pxc.configuration` or in the `<cluster-name>-pxc` ConfigMap or Secret. See [Configure MySQL options](options.md). Options that the Operator doesn't calculate are applied together with the calculated configuration.

If your configuration sets **any option that the Operator calculates**, the Operator doesn't calculate the configuration at all. The Operator uses your value and falls back to [tuning only the buffer pool and `max_connections`](options.md#auto-tuning-mysql-options), and records the `AutoConfigFallback` warning. The Operator checks the `[mysqld]`, `[server]` and versioned `[mysqld-*]` sections, with or without the `loose_` prefix. Check your options against the [full list of tuned options](#full-list-of-tuned-options).

For example:

* `log_error_verbosity=3` keeps the calculation, because the Operator doesn't calculate this option.
* `max_connections=250` disables the calculation, because the Operator calculates `max_connections`.
* Any `wsrep_provider_options` line disables the calculation, even if it sets only one Galera option such as `gcs.fc_limit`. The Operator calculates `wsrep_provider_options` as a whole.

To keep the calculation, set only options that aren't in that list. The `auto-<cluster-name>-pxc` ConfigMap is the Operator's output, so it doesn't count as your configuration.

### Full list of tuned options

The Operator includes an option only when `pxc.autoConfig.version` falls inside the range of versions that support it. Read the ConfigMap to see the options and values for your cluster:

```bash
kubectl get configmap auto-<cluster-name>-pxc -o jsonpath='{.data.auto-config\.cnf}' -n <namespace>
```

??? note "InnoDB, connections, replication and Galera options"

    **InnoDB:**

    * `innodb_buffer_pool_size`, `innodb_buffer_pool_instances` and `innodb_buffer_pool_chunk_size`
    * `innodb_redo_log_capacity`, or `innodb_log_file_size` and `innodb_log_files_in_group` on versions that don't support `innodb_redo_log_capacity`
    * `innodb_flush_method` and `innodb_flush_log_at_trx_commit`
    * `innodb_io_capacity_max`, `innodb_purge_threads` and `innodb_parallel_read_threads`
    * `innodb_adaptive_hash_index`, `innodb_numa_interleave` and `innodb_monitor_enable`

    **Connections and session buffers:**

    * `max_connections` and `thread_cache_size`
    * `join_buffer_size`, `sort_buffer_size` and `read_rnd_buffer_size`
    * `tmp_table_size`, `max_heap_table_size` and `sync_binlog`

    **Replication applier:**

    * `replica_parallel_workers` and `replica_parallel_type`
    * `replica_preserve_commit_order`, `replica_exec_mode` and `replica_compressed_protocol`

    **Galera:**

    * `wsrep_sync_wait` and `wsrep_slave_threads`
    * `wsrep_trx_fragment_size` and `wsrep_trx_fragment_unit`
    * `wsrep_provider_options`, with `gcache.size`, `gcache.recover`, `pc.recovery`, `gcs.fc_limit`, `gcs.max_packet_size` and the `evs.*` group communication timeouts

### How calculated settings are applied

The Operator applies the calculated configuration the same way as your own options:

* Options that MySQL accepts at runtime are applied with `SET GLOBAL` on each Pod, with no restart.
* Options that MySQL accepts only at startup, such as `innodb_buffer_pool_instances`, and `wsrep_provider_options` keys that Galera can't change at runtime cause a rolling restart of the Percona XtraDB Cluster Pods.
* Removing an option from the configuration also causes a rolling restart.

See [How the Operator applies your configuration](options.md#how-the-operator-applies-your-configuration) and [Dynamic configuration](options.md#dynamic-configuration) for details.

Changing `pxc.resources` restarts the Percona XtraDB Cluster Pods anyway. The Operator includes the recalculated configuration in the same rolling restart. Plan a change of `pxc.resources` as a change-management event. See [Scale compute resources](scaling.md#scale-compute-resources).

When you first set `crVersion` to `1.21.0` with automatic configuration tuning turned on, the Operator restarts the Percona XtraDB Cluster Pods once to apply the calculated configuration.

## Verify the configuration

1. Read the calculated configuration:

    ```bash
    kubectl get configmap auto-<cluster-name>-pxc -o jsonpath='{.data.auto-config\.cnf}' -n <namespace>
    ```

    A full calculation contains `wsrep_provider_options` and the other options from the [list of tuned options](#full-list-of-tuned-options). If you see only `innodb_buffer_pool_size`, `innodb_buffer_pool_chunk_size` and `max_connections`, the Operator fell back to basic tuning. See [AutoConfigFallback warning](#autoconfigfallback-warning).

2. Check how the Operator applied it:

    ```bash
    kubectl get events -n <namespace> --field-selector involvedObject.name=<cluster-name>
    ```

    `MySQLConfigApplied` lists the options applied without a restart. `MySQLConfigRestart` lists the options that needed a rolling restart.

3. Compare a value on a running Pod with the ConfigMap. Get the `root` password from the [`<cluster-name>-secrets` Secret](users.md#system-users) and run:

    ```bash
    kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p -e "SHOW GLOBAL VARIABLES LIKE 'innodb_buffer_pool_size'"
    ```

## Turn off automatic configuration tuning

Set `pxc.autoConfig.enabled` to `false` and apply the Custom Resource. The Operator goes back to [tuning only the buffer pool and `max_connections`](options.md#auto-tuning-mysql-options). The options it no longer sets are removed from the configuration, so the Percona XtraDB Cluster Pods restart.

## Troubleshoot automatic configuration tuning

Check the cluster events first:

```bash
kubectl get events -n <namespace> --field-selector involvedObject.name=<cluster-name>
```

The Operator doesn't repeat a warning on every reconcile, so look for the latest event with each reason. For problems with applying the configuration to the Pods, see [Troubleshoot configuration changes](options.md#troubleshoot-configuration-changes).

### AutoConfigInsufficientStorage warning {: #autoconfiginsufficientstorage-warning}

**Symptom.** The Operator doesn't apply a new calculated configuration. The events include a warning with reason `AutoConfigInsufficientStorage`. The message names the size the redo log and gcache need, the size of the data volume, and the minimum volume size.

**Cause.** The redo log and the gcache follow the memory in `pxc.resources`, and together they would take more than 25% of the data volume. The Operator keeps the previous configuration so the Pods don't run out of disk space. See [Storage check](#storage-check).

**Fix.** Do one of the following, then let the Operator reconcile:

* [Increase the storage size](scaling-storage-resize.md) of the Percona XtraDB Cluster data volume to at least the size in the message.
* Lower the memory in `pxc.resources`, so that the Operator calculates a smaller redo log and gcache.

### AutoConfigVersionMismatch warning {: #autoconfigversionmismatch-warning}

**Symptom.** The Operator doesn't apply a new calculated configuration. The events include a warning with reason `AutoConfigVersionMismatch`, for example `autoConfig.version is 8.0.46, the cluster runs 8.4.8`.

**Cause.** The major and minor version in `pxc.autoConfig.version` differ from the version the cluster runs. The Operator keeps the current configuration, because options calculated for another version may stop MySQL from starting.

**Fix.** Set `pxc.autoConfig.version` to the version of your `pxc.image`. See [Keep the version in sync](#keep-the-version-in-sync).

### AutoConfigFallback warning {: #autoconfigfallback-warning}

**Symptom.** The cluster runs, but the `auto-<cluster-name>-pxc` ConfigMap contains only `innodb_buffer_pool_size`, `innodb_buffer_pool_chunk_size` and `max_connections`. The events include a warning with reason `AutoConfigFallback`. The message after `falling back to autotune:` gives the reason.

**Cause.** The Operator couldn't calculate the full configuration, so it tuned only the buffer pool and `max_connections`. Typical causes are:

* Your configuration sets an option that the Operator calculates. The message names the options. See [Automatic vs user-provided MySQL configuration](#automatic-vs-user-provided-mysql-configuration).
* `pxc.autoConfig.version` is outside the [supported versions](#supported-percona-xtradb-cluster-versions).

**Fix.**

1. Remove the named options from `pxc.configuration` or from the `<cluster-name>-pxc` ConfigMap or Secret. If you need one of them, keep it and accept the basic tuning.
2. If the version isn't supported, upgrade Percona XtraDB Cluster to a supported version and update `pxc.autoConfig.version`.

## See also

* [Configure MySQL options](options.md): add your own options and see how the Operator applies configuration changes.
* [Horizontal and vertical scaling](scaling.md): change the CPU and memory that the calculation uses.
* [Custom Resource options](operator.md#pxcautoconfigenabled): the `pxc.autoConfig` fields.
