---
title: Fine-tune MySQL options
description: MySQL options that the Operator tunes for Percona XtraDB Cluster, which changes apply without a restart and how to add your own options.
keywords: [my.cnf, MySQL options, configuration, ConfigMap, Secret, SET GLOBAL, calculator]
---

# Fine-tune MySQL options

The Operator tunes some MySQL options for you. You can add your own options from a [my.cnf :octicons-link-external-16:](https://dev.mysql.com/doc/refman/8.4/en/option-files.html) configuration file in the Custom Resource, a ConfigMap or a Secret. Starting with version 1.21.0, the Operator applies most changes to the running Pods without a restart.

To enable MySQL plugins and components, such as audit logging, password validation or connection throttling, see [MySQL plugins and components](mysql-plugins-components.md).

## What the Operator configures for you

The Operator always sets a few MySQL options from the Pod resources. With [automatic configuration tuning](autoconfig.md) turned on, it calculates a full configuration instead. Your own options take precedence:

| Your setup | What controls the configuration |
| --- | --- |
| Automatic configuration tuning off | [Basic auto-tuning](#auto-tuning-mysql-options): `innodb_buffer_pool_size` and `max_connections`, plus your options |
| Automatic configuration tuning on, your options don't include any option the Operator calculates | The calculated configuration plus your options |
| Automatic configuration tuning on, your options include an option the Operator calculates | Your options plus basic auto-tuning. The Operator records the `AutoConfigFallback` warning |

To let the Operator calculate the full configuration, see [Automatic configuration tuning](autoconfig.md).

### Auto-tuning MySQL options

When automatic configuration tuning is off, or when it [falls back](autoconfig.md#autoconfigfallback-warning), the Operator calculates these options from the memory limit of the Percona XtraDB Cluster container:

* `innodb_buffer_pool_size`: 75% of the memory limit, or 50% if less than about 1 GB would remain for everything else
* `innodb_buffer_pool_chunk_size`: set together with `innodb_buffer_pool_size` when the buffer pool is larger than 1 GiB, so the buffer pool size is a valid multiple of the chunk size
* `max_connections`: one connection per about 12 MiB of the memory limit

The Operator uses the memory limit from `pxc.resources.limits`. If no memory limit is set, the Operator doesn't auto-tune these options. The CPU isn't used.

The Operator doesn't auto-tune an option that you set yourself in `pxc.configuration`.

### Calculate an option from the memory limit

Starting with the Operator 1.12.0, you can use `{{'{{'}}containerMemoryLimit{{'}}'}}` as a value in `pxc.configuration` to calculate your own value from the memory limit:

```yaml
pxc:
  configuration: |
    [mysqld]
    innodb_buffer_pool_size={{'{{'}}containerMemoryLimit * 3 / 4{{'}}'}}
```

## Before you change options

The Operator passes the options you define to MySQL as they are. It doesn't check them for typos or for compatibility with Percona XtraDB Cluster. An incompatible value can break replication between the nodes or prevent MySQL from starting. Kubernetes still accepts the Custom Resource.

Before you apply a change, check the option's requirements and restrictions in the [Percona XtraDB Cluster limitations :octicons-link-external-16:](https://docs.percona.com/percona-xtradb-cluster/8.4/limitation.html) and the [Percona XtraDB Cluster documentation :octicons-link-external-16:](https://docs.percona.com/percona-xtradb-cluster/8.4/).

For example, Percona XtraDB Cluster replicates only InnoDB tables, and the general query log can't be written to a table. Set `log_output=FILE` if you turn on `general_log`.

## Pass your own options

You can pass options in the Custom Resource, in a ConfigMap or in a Secret. Use a Secret if the options hold sensitive data. If you supply options in more than one way, the Operator uses only one of them, in this order of preference:

1. A Secret named `<cluster-name>-pxc`
2. The `pxc.configuration` option in the Custom Resource
3. A ConfigMap named `<cluster-name>-pxc`

To find the cluster name, run `kubectl get pxc -n <namespace>`.

The examples use `cluster1` as the cluster name. Put options for the server in the `[mysqld]` section. Options for State Snapshot Transfer go in the `[sst]` section.

=== "Custom Resource"

    <a name="edit-the-deploycryaml-file"></a>
    Add the options to the `pxc.configuration` subsection of the `deploy/cr.yaml` file:

    ```yaml
    spec:
      pxc:
        configuration: |
          [mysqld]
          max_connections=250
          [sst]
          wsrep_debug=CLIENT
    ```

    Apply the Custom Resource:

    ```bash
    kubectl apply -f deploy/cr.yaml -n <namespace>
    ```

    See the [Custom Resource options](operator.md#pxcconfiguration) for details.

=== "ConfigMap"

    <a name="use-a-configmap"></a>
    Create a `my-pxc-config.yaml` file. Name the ConfigMap after your cluster with the `-pxc` suffix, and put the options in the `my.cnf` key:

    ```yaml
    apiVersion: v1
    kind: ConfigMap
    metadata:
      name: cluster1-pxc
    data:
      my.cnf: |
        [mysqld]
        max_connections=250
        [sst]
        wsrep_debug=CLIENT
    ```

    Apply it:

    ```bash
    kubectl apply -f my-pxc-config.yaml -n <namespace>
    ```

    You can also create the ConfigMap from an existing `my.cnf` file:

    ```bash
    kubectl create configmap cluster1-pxc --from-file=my.cnf -n <namespace>
    ```

=== "Secret"

    <a name="use-a-secret-object"></a>
    Create a `my-pxc-secret.yaml` file. Name the Secret after your cluster with the `-pxc` suffix, and put the options in the `my.cnf` key. With `stringData`, Kubernetes encodes the value for you:

    ```yaml
    apiVersion: v1
    kind: Secret
    metadata:
      name: cluster1-pxc
    stringData:
      my.cnf: |
        [mysqld]
        max_connections=250
        [sst]
        wsrep_debug=CLIENT
    ```

    Apply it:

    ```bash
    kubectl apply -f my-pxc-secret.yaml -n <namespace>
    ```

    You can also create the Secret from an existing `my.cnf` file:

    ```bash
    kubectl create secret generic cluster1-pxc --from-file=my.cnf -n <namespace>
    ```

The Operator applies the change automatically. See [How the Operator applies your configuration](#how-the-operator-applies-your-configuration).

<a name="dynamic-configuration"></a>

## How the Operator applies your configuration

!!! note "Version added: [1.21.0](ReleaseNotes/index.md)"

Starting with version 1.21.0, the Operator applies options that MySQL can change at runtime with the `SET GLOBAL` command, and the Pods keep running. These are [dynamic system variables :octicons-link-external-16:](https://dev.mysql.com/doc/refman/8.4/en/dynamic-system-variables.html) and many Galera settings in `wsrep_provider_options`. It restarts the Percona XtraDB Cluster Pods one by one only when a change requires it. This applies to your own options and to the options that [automatic configuration tuning](autoconfig.md) calculates.

Use this to tune a live cluster without a rolling restart, for example to raise `max_connections` during peak traffic, adjust I/O-related settings, or turn on query logging to investigate an incident.

For clusters with `crVersion` earlier than `1.21.0`, any configuration change restarts the Percona XtraDB Cluster Pods.

!!! warning

    The Operator doesn't validate options. A change that skips the rolling restart takes effect on the running cluster at once. Review [Before you change options](#before-you-change-options) first.

### Which changes restart the Pods

When you change the Custom Resource, ConfigMap or Secret, the Operator compares the new configuration with the last configuration it applied. It keeps the applied configuration in the `<cluster-name>-pxc-applied-config` Secret.

| Change | What the Operator does |
| --- | --- |
| No value differs from the applied configuration | Nothing |
| You add or change a dynamic variable in the `[mysqld]` section | Runs `SET GLOBAL` on every Percona XtraDB Cluster Pod. No restart |
| MySQL rejects the change, for example because the variable is read-only | Rolling restart, so the Pods start with the new configuration file |
| The option isn't a system variable and MySQL reads it only at startup | Rolling restart. If the option name has a typo, MySQL fails to start |
| An option with the `loose_` prefix that MySQL doesn't know | Skips it |
| You remove a variable or a key from `wsrep_provider_options` | Rolling restart, so MySQL falls back to the default value |
| You change the `[sst]` section or any section other than `[mysqld]` and `[server]` | Rolling restart |

### When the Operator applies changes

The Operator runs `SET GLOBAL` only when the cluster is `ready` and all Percona XtraDB Cluster Pods are running and ready. It waits while:

* The cluster is paused
* A storage resize is in progress
* A rolling restart is in progress

If a configuration change comes together with a change that restarts the Pods anyway, such as new `pxc.resources`, the Operator includes the new configuration in that rolling restart.

When you first set `crVersion` to `1.21.0`, the Operator records the configuration the Pods run. It restarts the Pods once if the configuration changed before the upgrade or if [automatic configuration tuning](autoconfig.md) is turned on.

### Changes made directly on the server

The Operator doesn't watch the live `GLOBAL` values on the server. If you connect to a Pod and change a dynamic variable with the `SET GLOBAL` command yourself, the Operator leaves that change in place until you update the configuration you declared. A later Pod restart reloads the configuration file, so a manual change that isn't in the Custom Resource, ConfigMap or Secret is lost. Other Pods don't get the change at all.

To keep a value you already set with `SET GLOBAL`, add it to the Custom Resource, ConfigMap or Secret. The Operator runs `SET GLOBAL` again and doesn't restart the Pods.

## Verify the change

1. Check how the Operator applied the change:

    ```bash
    kubectl get events -n <namespace> --field-selector involvedObject.name=<cluster-name>
    ```

    `MySQLConfigApplied` lists the options applied without a restart. `MySQLConfigRestart` lists the options that needed a rolling restart.

2. Check the value on a Pod. Get the `root` password from the [`<cluster-name>-secrets` Secret](users.md#system-users) and run:

    ```bash
    kubectl exec -it <cluster-name>-pxc-0 -c pxc -n <namespace> -- \
      mysql -uroot -p -e "SHOW GLOBAL VARIABLES LIKE 'max_connections'"
    ```

## Troubleshoot configuration changes

### Configuration change isn't applied

**Symptom.** You changed an option, but `SHOW GLOBAL VARIABLES` on the Pods shows the old value and there is no `MySQLConfigApplied` or `MySQLConfigRestart` event.

**Cause.** The Operator applies changes only when the cluster and all Percona XtraDB Cluster Pods are ready. See [When the Operator applies changes](#when-the-operator-applies-changes). With [automatic configuration tuning](autoconfig.md), the `AutoConfigInsufficientStorage` and `AutoConfigVersionMismatch` warnings also hold the configuration back.

**Fix.**

1. Check the cluster state with `kubectl get pxc <cluster-name> -n <namespace>`. Wait until it is `ready`, or [resume](pause.md) a paused cluster.
2. Check the events for warnings and follow the fix for each. See [Troubleshoot automatic configuration tuning](autoconfig.md#troubleshoot-automatic-configuration-tuning).

### MySQLConfigSyncFailed warning

**Symptom.** The events include a warning with reason `MySQLConfigSyncFailed`.

**Cause.** The Operator couldn't apply the configuration, for example because it couldn't connect to a Pod or MySQL returned an unexpected error. The message names the Pod and the option.

**Fix.**

1. Check the message and the Operator log for the Pod and the option it names.
2. Fix the option or the cause of the connection problem. The Operator retries on the next reconcile, and the options it couldn't apply are set again.

### Pods restart after a configuration change

**Symptom.** The Percona XtraDB Cluster Pods restart one by one after you change the configuration. The events include `MySQLConfigRestart` with a list of options.

**Cause.** At least one of the listed options can't change at runtime, or you removed an option. See [Which changes restart the Pods](#which-changes-restart-the-pods).

**Fix.** No fix is needed. To avoid unexpected restarts, plan changes of static options and option removals as change-management events.

## Next steps

* [Automatic configuration tuning](autoconfig.md): let the Operator calculate a full MySQL and Galera configuration from your resources and workload.
* [MySQL plugins and components](mysql-plugins-components.md): turn on audit logging, password validation and other features.
* [Custom Resource options](operator.md#pxcconfiguration): the `pxc.configuration` field and the other PXC options.
