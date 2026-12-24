# Delete the unneeded backup

The maximum amount of stored backups is controlled by the [backup.schedule.keep](operator.md#backupschedulekeep)
option (only successful backups are counted). Older backups are automatically
deleted, so that amount of stored backups do not exceed this number. Setting
`keep=0` or removing this option from `deploy/cr.yaml` disables automatic
deletion of backups.

Manual deleting of a previously saved backup requires not more than the backup
name. This name can be taken from the list of available backups returned
by the following command:

```bash
kubectl get pxc-backup
```

When the name is known, backup can be deleted as follows:

```bash
kubectl delete pxc-backup/<backup-name>
```

## Delete incremental backups

The Operator deletes incremental backups from the end of the backup chain. To learn how chains work, see [Incremental backups](backups-incremental.md#backup-chains).

* When you delete an incremental backup, the Operator always deletes its files from storage too.
* You can delete only the newest incremental backup of a chain. If you delete one from the middle, the Operator keeps it until you delete all later backups of the chain. Until then, the backup object has the `metadata.deletionTimestamp` field set, while `kubectl get pxc-backup` still shows its status as `Succeeded`.
* To delete a whole chain, delete its full backup. If it has the `percona.com/delete-backup` finalizer, the Operator deletes all incremental backups of the chain, newest first, and then the full backup.
* If the full backup doesn't have the `percona.com/delete-backup` finalizer, the Operator deletes only the full backup object. The incremental backup objects and the files of the whole chain stay in storage. You can still restore any incremental backup of this chain with the `backupName` option.

To check that a deleted incremental backup waits for later backups, look at its finalizers:

```bash
kubectl get pxc-backup <backup-name> -o jsonpath='{.metadata.finalizers}'
```

If the output still contains `percona.com/delete-backup` after you requested deletion, cleanup is still pending. Check the Operator log: `Cannot delete incremental backup which is in middle of the chain` confirms that later backups still depend on it. Storage access errors can also prevent cleanup. See [Deleted incremental backup stays in `Terminating`](debug-backups.md#deleted-incremental-backup-stays-in-terminating).
