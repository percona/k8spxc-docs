# Install Percona XtraDB Cluster on Rancher Kubernetes Engine (RKE2)

This guide shows you how to deploy Percona Operator for MySQL based on Percona XtraDB Cluster on [Rancher Kubernetes Engine (RKE2) :octicons-link-external-16:](https://docs.rke2.io/). RKE2 is a [Cloud Native Computing Foundation (CNCF) certified :octicons-link-external-16:](https://www.cncf.io/training/certification/software-conformance/) Kubernetes distribution. Run it on its own, or manage it with the [Rancher :octicons-link-external-16:](https://ranchermanager.docs.rancher.com/) Kubernetes management platform.

This guide assumes some experience with RKE2. For more information, see the [RKE2 documentation :octicons-link-external-16:](https://docs.rke2.io/).

## Prerequisites

You need the following:

1. Linux hosts that meet the [RKE2 requirements :octicons-link-external-16:](https://docs.rke2.io/install/requirements). Use at least three nodes so the Operator can schedule Percona XtraDB Cluster Pods. See the [system requirements](System-Requirements.md#resource-limits).

2. Root or sudo access on each host, to install and start RKE2.

3. `kubectl`, to manage the cluster. Install it [following the official instructions :octicons-link-external-16:](https://kubernetes.io/docs/tasks/tools/install-kubectl/). RKE2 also installs a `kubectl` binary at `/var/lib/rancher/rke2/bin/` on server nodes. That directory is not on `PATH` by default.

4. A Rancher management server, if you provision and manage the cluster from the Rancher UI instead of installing RKE2 yourself. See the [Rancher documentation :octicons-link-external-16:](https://ranchermanager.docs.rancher.com/).

## Create the RKE2 cluster

Create the cluster with the [RKE2 installation script :octicons-link-external-16:](https://docs.rke2.io/install/quickstart), or [provision it through Rancher :octicons-link-external-16:](https://ranchermanager.docs.rancher.com/how-to-guides/new-user-guides/launch-kubernetes-with-rancher). Both options give you a standard Kubernetes API endpoint that the Operator uses.

## Configure kubectl access

On a server node, RKE2 writes the kubeconfig file to `/etc/rancher/rke2/rke2.yaml`. Copy that file to your workstation and point kubectl at it:

```bash
mkdir -p ~/.kube
sudo cat /etc/rancher/rke2/rke2.yaml > ~/.kube/rke2.yaml
export KUBECONFIG=~/.kube/rke2.yaml
```

If you connect from a remote machine, replace `127.0.0.1` in the kubeconfig `server:` URL with the address of the RKE2 server node.

Check that the nodes are ready:

```bash
kubectl get nodes
```

## Configure storage

Percona XtraDB Cluster stores database data on PersistentVolumes. Check whether the cluster has a default StorageClass:

```bash
kubectl get storageclass
```

RKE2 does not install a default StorageClass. For a test cluster, install the [Local Path Provisioner :octicons-link-external-16:](https://github.com/rancher/local-path-provisioner). For production, use a Container Storage Interface (CSI) driver that fits your infrastructure. [Longhorn :octicons-link-external-16:](https://longhorn.io/) is a common choice when Rancher manages the cluster.

If the cluster has no default StorageClass, set [`pxc.volumeSpec.persistentVolumeClaim.storageClassName`](operator.md#pxcvolumespecpersistentvolumeclaimstorageclassname) in the Custom Resource to the StorageClass you installed. The default `deploy/cr.yaml` leaves this field commented out, so Kubernetes uses the default StorageClass. The default `daily-backup` schedule stores backups on the `fs-pvc` volume, which is also a PersistentVolumeClaim with no StorageClass set. Set `storageClassName` there too.

## Install the Operator and deploy your Percona XtraDB Cluster

1. Create a namespace and set the context. Replace `<namespace name>` with a descriptive name:

    ```bash
    kubectl create namespace <namespace name>
    kubectl config set-context $(kubectl config current-context) --namespace=<namespace name>
    ```

    When the commands succeed, kubectl reports that the namespace was created and the context was modified.

2. Deploy the Operator:

    ```bash
    kubectl apply --server-side -f https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v{{ release }}/deploy/bundle.yaml
    ```

    ??? example "Expected output"

        ``` {.text .no-copy}
        customresourcedefinition.apiextensions.k8s.io/perconaxtradbclusterbackups.pxc.percona.com serverside-applied
        customresourcedefinition.apiextensions.k8s.io/perconaxtradbclusterrestores.pxc.percona.com serverside-applied
        customresourcedefinition.apiextensions.k8s.io/perconaxtradbclusters.pxc.percona.com serverside-applied
        role.rbac.authorization.k8s.io/percona-xtradb-cluster-operator serverside-applied
        serviceaccount/percona-xtradb-cluster-operator serverside-applied
        rolebinding.rbac.authorization.k8s.io/service-account-percona-xtradb-cluster-operator serverside-applied
        deployment.apps/percona-xtradb-cluster-operator serverside-applied
        ```

3. Deploy Percona XtraDB Cluster:

    ```bash
    kubectl apply -f https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v{{ release }}/deploy/cr.yaml
    ```

    ??? example "Expected output"

        ``` {.text .no-copy}
        perconaxtradbcluster.pxc.percona.com/cluster1 created
        ```

    !!! note

        The default configuration runs three HAProxy Pods and three Percona XtraDB Cluster Pods. See [`deploy/cr.yaml` :octicons-link-external-16:](https://raw.githubusercontent.com/percona/percona-xtradb-cluster-operator/v{{ release }}/deploy/cr.yaml) and [Custom Resource options](operator.md). To change settings before you apply the file, see [Install Percona XtraDB Cluster with customized parameters](custom-install.md).

4. Wait until the cluster reports the `ready` status:

    ```bash
    kubectl get pxc
    ```

    ??? example "Expected output"

        ``` {.text .no-copy}
        NAME       ENDPOINT                   STATUS   PXC   PROXYSQL   HAPROXY   AGE
        cluster1   cluster1-haproxy.default   ready    3                3         5m51s
        ```

## Verifying the cluster operation

The cluster can take ten minutes to start. When `kubectl get pxc` shows the `ready` status, connect to the cluster.

{% include 'assets/fragments/connectivity.txt' %}

## Troubleshooting

If `kubectl get pxc` does not show the `ready` status, check the Pods:

```bash
kubectl get pods
```

??? example "Expected output"

    --8<-- "cli/kubectl-get-pods-response.md"

If a Pod reports an error, inspect it:

```bash
kubectl describe pod cluster1-pxc-2
```

Look for `Warning` events, then correct the configuration. One example is a scheduling failure when the cluster has fewer nodes than the Pod anti-affinity rules require:

`Warning  FailedScheduling  68s (x4 over 2m22s)  default-scheduler  0/1 nodes are available: 1 node(s) didn’t match pod affinity/anti-affinity, 1 node(s) didn’t satisfy existing pods anti-affinity rules.`

If Pods stay in the `Pending` state because volumes are not provisioned, confirm that a StorageClass exists and that the Custom Resource references it.

## Removing the RKE2 cluster

To delete a cluster that you installed with the RKE2 installation script, run the uninstall script on each node. Start with the agent nodes, then uninstall the server nodes:

```bash
/usr/local/bin/rke2-uninstall.sh
```

On a read-only or btrfs filesystem, the script is `/opt/rke2/bin/rke2-uninstall.sh`.

If you created the cluster in Rancher, delete the cluster in the Rancher UI instead.

!!! warning

    After you delete the cluster, all data stored in it is lost.
