## Assumptions

For the procedures in this tutorial, we assume that you have set up the `Smart Update` strategy to update the objects in your database cluster.

Read more about the Smart Update strategy and other available ones in the [Upgrade strategies](update.md#update-strategies) section.

## Before you start

1. Update the PMM Server before you upgrade the PMM Client. Use a PMM Client image compatible with PMM3. Check [Percona certified images](images.md).

2. If you are using [custom configuration for HAProxy](haproxy-conf.md#passing-custom-configuration-options-to-haproxy), check the HAProxy configuration file provided by the Operator **before the upgrade**. Find the `haproxy-global.cfg` for the Operator version   {{ release }} [here :octicons-link-external-16:](https://github.com/percona/percona-docker/blob/pxc-operator-{{ release }}/haproxy/dockerdir/etc/haproxy/haproxy-global.cfg)).

    Make sure that your custom config is still compatible with the new variant, and make necessary additions, if needed.
