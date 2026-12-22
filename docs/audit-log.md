---
title: Configure audit logging
description: Record connections and changes in Percona XtraDB Cluster with audit log filters that the Operator manages, collects and rotates.
keywords: [audit log, audit_log_filter, compliance, security, log collector, Fluent Bit]
---

# Configure audit logging

!!! admonition "Version added: [1.21.0](ReleaseNotes/Kubernetes-Operator-for-PXC-RN1.21.0.md)" 

An audit log records who connects to your database and what they change. Enabling it in your cluster helps you meet compliance requirements and investigate security incidents. When the Operator manages audit logging for you, you also get the following:

* **One place to configure.** You turn auditing on and off and choose what to record in the Custom Resource. You don't log in to each node, and the database doesn't restart.
* **The same rules on every node.** The Operator applies your filters to all nodes and checks that each node uses them.
* **Records collected from the Pods.** The log collector ships them with your other logs to the storage you already use.
* **Rotated audit files.** The audit files are rotated on your log rotation schedule.

!!! warning "Turning on audit logging overrides a manual audit setup"

    Turning on audit logging replaces your existing audit rules. Refer to [Move from a manual audit setup](#move-from-a-manual-audit-setup) first if you configured audit logging yourself and want to keep your configuration.

## How it works

The audit log filter decides what to record with filters. A filter is a JSON definition of the events to log. A rule assigns a filter to an account. You define the filters in the `pxc.auditLog` subsection of the Custom Resource:

* `filter` applies to all accounts. If you leave it empty, the Operator uses its [built-in filter](#the-built-in-filter).
* `userFilters` assigns its own filter to a specific account. That filter replaces the `filter` for the account.

When you turn on audit logging, the Operator does the following:

1. Makes sure the audit log filter is installed. The `component_audit_log_filter` component is [installed by default](mysql-plugins-components.md#what-comes-with-percona-xtradb-cluster-80-and-84) on Percona XtraDB Cluster 8.4 created with Operator 1.20.0 or later. If you upgrade the Operator from an earlier version to 1.21.0 and the component is missing, the Operator installs it. On 8.0, the Operator installs the `audit_log_filter` plugin.
2. It starts a new audit file on every Pod, so that the records made before you turned on auditing stay in a separate file.
3. On one Pod, it creates the filters and assigns them to the accounts. Galera replicates the filters and rules to the other Pods. The Custom Resource becomes the only source of audit rules.
4. It makes the other Pods reload the rules, checks that every Pod uses them, and reports the result in the cluster status.

The Pods don't restart when you turn audit logging on or off or change the filters.

Each Pod writes its records to `/var/lib/mysql/audit_filter.log` on its data volume. If the [log collector](persistent-logging.md) is enabled, Fluent Bit reads this file and sends the records to the same outputs as your other logs. The server rotates the audit file and removes old files. See [Collect and rotate audit records](#collect-and-rotate-audit-records).

### The built-in filter

The built-in filter is a filter that comes with the Operator. 

It records the following events:

* Connection events: connect, disconnect and change of user
* `CREATE TABLE`, `ALTER TABLE` and `DROP TABLE` statements
* `CREATE USER` statements

The built-in filter doesn't record queries that read or change data, such as `SELECT`, `INSERT` or `UPDATE`. This keeps the audit log small. To record more, write your own filter. See [Choose what to record](#choose-what-to-record).

The built-in filter also records the health check records and the Operator's connection to the cluster. To keep these records out of your audit log, see [Leave out health check records](#leave-out-health-check-records).

In the database, the built-in filter is named `percona_operator_audit_default_v1`.

## Before you start

* The Operator and `spec.crVersion` run version 1.21.0 or later.
* The cluster runs Percona XtraDB Cluster 8.0.45 or later, or 8.4.8 or later.
* The cluster isn't a replica in [cross-site replication](replication.md). The Operator doesn't support audit logging on a replica cluster.
* The legacy `audit_log` plugin isn't active. Audit logging uses `audit_log_filter` instead.
* The [log collector](persistent-logging.md) is enabled, if you want the Operator to collect the records. It's enabled by default. Without it, the records stay only in the audit files on each Pod.

## Move from a manual audit setup

If you set up audit logging yourself before version 1.21.0, it keeps working when you upgrade to 1.21.0. The upgrade doesn't change your filters and rules. The Operator takes them over only when you set `pxc.auditLog.enabled` to `true`.

When you turn it on, only the rules in the Custom Resource stay in force:

* The Operator removes the rules that assign your filters to accounts. It reports each replaced rule with an `AuditRuleReplaced` event.
* Your filters stay in the database, but no account uses them anymore.
* Your audit log filter settings in `pxc.configuration`, such as the format, stay as they are.
* The log collector ships the audit file.

Setting `enabled` back to `false` doesn't restore the replaced rules. To keep your rules, move them to the Custom Resource in the same change that turns audit logging on.

To move your setup to the Custom Resource:

1. List your filters and rules:

    ```sql
    SELECT * FROM mysql.audit_log_filter;
    SELECT * FROM mysql.audit_log_user;
    ```

    `mysql.audit_log_filter` holds the filters. `mysql.audit_log_user` shows which filter each account uses.

2. Copy the filters to the Custom Resource:

    * The filter assigned to `%` goes to `pxc.auditLog.filter`. If you leave `filter` empty, the [built-in filter](#the-built-in-filter) applies to `%`.
    * The filter of each other account goes to `pxc.auditLog.userFilters`, with the account as `name@host`.

3. If you added your own Fluent Bit input for the audit file to `logcollector.configuration`, remove it. Otherwise the records are shipped twice. Changing `logcollector.configuration` restarts the Pods.

4. In the same change, set `pxc.auditLog.enabled` to `true`. Apply the Custom Resource.

5. Check the events for rules the Operator replaced:

    ```bash
    kubectl get events -n <namespace> --field-selector reason=AuditRuleReplaced
    ```

## Turn on audit logging

1. Edit the `deploy/cr.yaml` file and set `pxc.auditLog.enabled` to `true`:

    ```yaml
    spec:
      pxc:
        auditLog:
          enabled: true
    ```

2. Apply the change:

    ```bash
    kubectl apply -f deploy/cr.yaml -n <namespace>
    ```

With no filter set, the Operator records events for all accounts with its [built-in filter](#the-built-in-filter).

## Choose what to record

Write your own filters to record more or fewer events. For the filter syntax and the events you can filter on, see [Write audit_log_filter definitions :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/write-filter-definitions.html) in the Percona Server for MySQL documentation.

### Set the filter for all accounts

Set the filter in `pxc.auditLog.filter`. For example, the following filter records connection events and every statement that changes rows: `INSERT`, `UPDATE` and `DELETE`. Unlike the built-in filter, it doesn't record changes to tables or users:

```yaml
spec:
  pxc:
    auditLog:
      enabled: true
      filter: |
        {
          "filter": {
            "class": [
              { "name": "connection" },
              {
                "name": "table_access",
                "event": [
                  { "name": "insert" },
                  { "name": "update" },
                  { "name": "delete" }
                ]
              }
            ]
          }
        }
```

<!-- Verification: filter syntax from the MySQL 8.4 reference manual, "Writing Audit Log Filter Definitions" (table_access event subclasses). NOT live-tested. -->

### Set a filter for an account

Add an entry to `pxc.auditLog.userFilters` for each account that needs its own filter. For example, the following entry records all events of the `app` account from any host:

```yaml
spec:
  pxc:
    auditLog:
      enabled: true
      userFilters:
        - user: app@%
          filter: |
            {"filter": {"log": true}}
```

Write the account as `name@host`. The name can't contain `%`, `@`, `*` or `|`. Each account can appear only once, and two entries that differ only in letter case are rejected.

A filter can be up to 16384 characters long. If a filter isn't a valid JSON object, the Operator keeps the previous filters in force and reports an error. See [Troubleshooting](#troubleshooting).

### Leave out health check records

By default, the audit log records the connections of the health checks and of the Operator. The proxies and the Kubernetes probes connect as the `monitor` user. The Operator connects as the `operator` user. Every check adds two records, a connect and a disconnect.

You can handle these records in one of the following ways:

* Keep them, and filter out the `monitor` and `operator` accounts where you read the logs, for example in Kibana.
* Turn off auditing for an account. Give it a filter that records nothing in `pxc.auditLog.userFilters`. The audit log then has no records of this account. For example, for `monitor`:

    ```yaml
    spec:
      pxc:
        auditLog:
          enabled: true
          userFilters:
            - user: monitor@%
              filter: |
                {"filter": {"log": false}}
    ```

* Leave out connection events. Write a filter without the `connection` class, for an account or for all accounts. The audit log then has no connect and disconnect records for those accounts. See [Write audit_log_filter definitions :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/write-filter-definitions.html) for the filter syntax.

### Change the filters

Edit the filters in the Custom Resource and apply it. The Operator updates the filters on all Pods without a restart.

On Percona XtraDB Cluster 8.4, sessions that were open before the change keep the previous filter until they reconnect.

## Verify audit logging

1. Check the audit log status of the cluster:

    ```bash
    kubectl get pxc <cluster-name> -n <namespace> -o json | jq '.status.auditLog'
    ```

    ??? example "Sample output"

        ```{.json .no-copy}
        {
          "message": "sessions opened before the change are not recorded until they reconnect",
          "ready": 3,
          "size": 3,
          "state": "enabled"
        }
        ```

    Audit logging works on every Pod when `state` is `enabled` and `ready` equals `size`. The `message` field lists anything that needs your attention. On Percona XtraDB Cluster 8.4, it reminds you that sessions opened before you turned on audit logging or changed the filters are recorded only after they reconnect.

2. See the latest records on a Pod:

    ```bash
    kubectl exec <cluster-name>-pxc-0 -c pxc -n <namespace> -- tail -n 20 /var/lib/mysql/audit_filter.log
    ```

3. If the log collector is enabled, check that it ships the records:

    ```bash
    kubectl logs <cluster-name>-pxc-0 -c logs -n <namespace> | grep audit_filter | tail -n 1
    ```

    Each audit record is one log entry. The `log` field holds the record, and the `file` field holds the path of the audit file:

    ??? example "Sample output"

        ```{.json .no-copy}
        {"log":" <AUDIT_RECORD>\n  <TIMESTAMP>2026-12-21T17:05:45</TIMESTAMP>\n  <RECORD_ID>675_2026-12-21T17:05:45</RECORD_ID>\n  <NAME>Quit</NAME>\n  <CONNECTION_ID>376</CONNECTION_ID>\n  <STATUS>0</STATUS>\n  <STATUS_CODE>0</STATUS_CODE>\n  <USER>monitor</USER>\n  <OS_LOGIN/>\n  <HOST/>\n  <IP>10.124.0.29</IP>\n  <COMMAND_CLASS>connect</COMMAND_CLASS>\n  <CONNECTION_TYPE>SSL</CONNECTION_TYPE>\n </AUDIT_RECORD>\n","file":"/var/lib/mysql/audit_filter.log"}
        ```

## Collect and rotate audit records

When the log collector is enabled, Fluent Bit reads the audit file of each Pod and sends the records to the outputs you configured for the log collector. Audit records carry the tag `<namespace>.<pod>.audit_filter.log`, so you can route them to their own output, for example to long-term storage. See [Persistent logging](persistent-logging.md) to configure the outputs.

### Rotation

The server rotates the audit file itself: it renames the current file to `audit_filter.<timestamp>.log` and starts a new one. Rotation happens in the following cases:

* On the log rotation schedule, set in `logcollector.logRotate.schedule`. Default is at midnight. The `logrotate` container asks the server to rotate. This needs the log collector.
* When the current file grows larger than `audit_log_filter.rotate_on_size`, 1 GiB by default.

When `mysqld` restarts, it also starts a new file.

Don't add your own logrotate rule for `audit_filter.log`. See [Log rotation](log-rotation.md) to change the schedule.

### Retention

The server also removes old audit files. It keeps them within one of two limits on each node:

* `audit_log_filter.max_size`: the total size of the audit files, 1 GiB by default.
* `audit_log_filter.prune_seconds`: the age of the files, off by default.

Setting one of them to a value other than `0` turns the other one off. The server checks the limit when it rotates the file on schedule or by size, and when you change the limit. Between checks, the files can take more space than `max_size`. A restart of `mysqld` doesn't remove old files.

Set the limits in `pxc.configuration`. For example, keep the audit files for 30 days:

=== "Percona XtraDB Cluster 8.4"
    
    Use dots in the variable names on 8.4:

    ```yaml
    spec:
      pxc:
        configuration: |
          [mysqld]
          loose-audit_log_filter.prune_seconds=2592000
    ```

=== "Percona XtraDB Cluster 8.0"

    Use underscores in the variable names on 8.0:

    ```yaml
    spec:
      pxc:
        configuration: |
          [mysqld]
          loose-audit_log_filter_prune_seconds=2592000
    ```

The `loose-` prefix lets MySQL start before the audit log filter is installed. See [Configure plugins and components with the `loose-` prefix](mysql-plugins-components.md#configure-plugins-and-components-with-the-loose-prefix). For all audit log filter variables, see the Percona Server for MySQL documentation for [8.4 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/audit-log-filter-variables.html) or [8.0 :octicons-link-external-16:](https://docs.percona.com/percona-server/8.0/audit-log-filter-variables.html).

Plan the size of the data volume for the audit files. They share it with the data.

### Other audit file settings

Use `pxc.configuration` to set the other settings of the audit file, such as its format or the rotation size. The `pxc.auditLog` subsection has no fields for them. For example:

=== "Percona XtraDB Cluster 8.4"

    ```yaml
    spec:
      pxc:
        configuration: |
          [mysqld]
          loose-audit_log_filter.rotate_on_size=104857600
          loose-audit_log_filter.format=JSON
    ```

=== "Percona XtraDB Cluster 8.0"

    ```yaml
    spec:
      pxc:
        configuration: |
          [mysqld]
          loose-audit_log_filter_rotate_on_size=104857600
          loose-audit_log_filter_format=JSON
    ```

For more examples, see [Configuration examples for plugins and components](mysql-plugins-components-examples.md#audit_log_filter).

The format takes effect only after `mysqld` restarts. Don't change the name of the audit file: the log collector reads only `audit_filter.log`.

<!-- Verification: Natalie (developer), 2026-12-21, answer to question 6 (her example uses loose_; the page uses loose- to match mysql-plugins-components.md). Format is read-only per the Percona Server variables page. File path fixed in build/logcollector/fluentbit (code-confirmed). Which formats the Fluent Bit multiline parser handles: NOT verified, OLD and JSONL are doubtful. NOT live-tested. -->

## Turn off audit logging

Set `pxc.auditLog.enabled` to `false` and apply the Custom Resource.

The Operator removes the rules and filters it created on all Pods. It waits until all Pods are ready to do this, and the status shows `disabling` until then.

The following stays in place:

* The `audit_log_filter` plugin or component remains installed.
* Rules that you created outside the Operator remain in force. The status message lists them.
* The audit files stay on the data volumes.

## Troubleshooting

When audit logging fails, `.status.auditLog.state` is `error` and `.status.auditLog.message` says why. The Operator also records an `AuditLogError` event.

### The status says the filter is not valid JSON

**Symptom.** The message starts with `auditLog.filter: not valid JSON` or `auditLog.userFilters[<account>]`.

**Cause.** A filter in the Custom Resource isn't valid JSON. The Operator keeps the previous filters in force.

**Fix.** Correct the filter and apply the Custom Resource.

### The status says the legacy audit_log plugin is active

**Symptom.** The message is `the legacy audit_log plugin is active`.

**Cause.** The older `audit_log` plugin is loaded. It can't run together with the audit log filter.

**Fix.** Remove the `audit_log` plugin from your MySQL configuration and uninstall it. Then the Operator continues.

### The status says the audit filters differ between Pods

**Symptom.** The message says that the audit filters or rules on some Pods differ from another Pod, and that nothing is written.

**Cause.** The `mysql.audit_log_filter` and `mysql.audit_log_user` tables aren't the same on every Pod. The Operator doesn't write filters until they are.

**Fix.** Compare the two tables on each Pod and make them the same. Then the Operator continues.

### The status stays enabling

**Symptom.** `state` stays `enabling`, and the message starts with `waiting for`.

**Cause.** The Operator waits for a running Smart Update, a running backup or ready Pods before it changes the filters.

**Fix.** Wait until the update or the backup finishes and all Pods are ready. The Operator then continues by itself.

### Rules you created disappeared

**Symptom.** Audit rules you created yourself no longer apply. `AuditRuleReplaced` events list them.

**Cause.** When audit logging is on, the Custom Resource is the only source of audit rules. The Operator replaces rules for accounts that aren't in it.

**Fix.** Add the accounts to `pxc.auditLog.userFilters`. See [Move from a manual audit setup](#move-from-a-manual-audit-setup).

For other issues, see [Initial troubleshooting](debug.md).

<!-- Verification: messages copied from pkg/controller/pxc/audit.go and pkg/pxc/audit/ on main 4745cc008. NOT live-tested. -->

## See also

* [Persistent logging](persistent-logging.md) to configure where the log collector sends the records.
* [Log rotation](log-rotation.md) to change the rotation schedule.
* [MySQL plugins and components](mysql-plugins-components.md) for the other extensions you can turn on.
* [Write audit_log_filter definitions :octicons-link-external-16:](https://docs.percona.com/percona-server/8.4/write-filter-definitions.html) in the Percona Server for MySQL documentation for the full filter syntax.
