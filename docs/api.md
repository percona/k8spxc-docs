# Percona Operator for MySQL API Documentation

Percona Operator for MySQL based on Percona XtraDB Cluster extends the Kubernetes API with [Custom Resources :octicons-link-external-16:](https://kubernetes.io/docs/concepts/extend-kubernetes/api-extension/custom-resources/): `PerconaXtraDBCluster`, `PerconaXtraDBClusterBackup` and `PerconaXtraDBClusterRestore`. The CustomResourceDefinitions in `deploy/crd.yaml` define them in the `pxc.percona.com` API group, version `v1`.

You can manage these resources with `kubectl` or by sending requests to the Kubernetes API server directly. This page shows both ways for common operations. For API access and authentication details, see the [Kubernetes API documentation :octicons-link-external-16:](https://kubernetes.io/docs/reference/using-api/).

## Prerequisites

Though you can use the `default` namespace, creating a custom namespace is a recommended best practice to isolate resources and workflows. The examples in this document use the namespace `pxc`. Replace it with your value, if it differs.

1. Create the namespace name you will use, if it doesn't exist:

    ```bash
    kubectl create namespace pxc
    ```

    Trying to create an already-existing namespace will show you a
    self-explanatory error message.

2. Update the context to the namespace you created so that subsequent requests land there:
   
    ```bash
    kubectl config set-context $(kubectl config current-context) --namespace=pxc
    ```

3. Prepare

    ```bash
    # set correct API address
    KUBE_CLUSTER=$(kubectl config view --minify -o jsonpath='{.clusters[0].name}')
    API_SERVER=$(kubectl config view -o jsonpath="{.clusters[?(@.name==\"$KUBE_CLUSTER\")].cluster.server}" | sed -e 's#https://##')

    # create service account and get token
    kubectl apply --server-side -f deploy/crd.yaml -f deploy/rbac.yaml -n pxc
    KUBE_TOKEN=$(kubectl create token percona-xtradb-cluster-operator -n pxc)
    ```

    `kubectl create token` issues a short-lived token, valid for one hour by default. Run it again when the token expires, or pass `--duration` to request a longer one.

## Create a new Percona XtraDB Cluster

**Description:**

```bash
The command to create a new Percona XtraDB Cluster with all its resources
```

**Kubectl Command:**

```bash
kubectl apply -f percona-xtradb-cluster-operator/deploy/cr.yaml
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPOST "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters" \
            -H "Content-Type: application/json" \
            -H "Accept: application/json" \
            -H "Authorization: Bearer $KUBE_TOKEN" \
            -d "@cluster.json"
```

**Request Body (cluster.json):**

{% include 'assets/fragments/api-create-cluster-request.txt' %}

**Inputs:**

> **Metadata**:


> 1. Name (String, min-length: 1) : `contains name of cluster`


> 2. finalizers (list of string) : `actions the Operator performs when you delete the cluster, such as percona.com/delete-pxc-pods-in-order`

> **Spec**:


> 1. secretsName (String, default: `<cluster-name>-secrets`) : `name of the Secret with system user passwords. The Operator creates it if it doesn't exist`


> 2. vaultSecretName (String, default: `<cluster-name>-vault`) : `name of the Secret with the HashiCorp Vault configuration for data-at-rest encryption`


> 3. sslSecretName (String, default: `<cluster-name>-ssl`) : `name of the Secret with TLS certificates for external communication. The Operator generates it if it doesn't exist`


> 4. sslInternalSecretName (String, default: `<cluster-name>-ssl-internal`) : `name of the Secret with TLS certificates for internal communication. The Operator generates it if it doesn't exist`


> 5. unsafeFlags (Object) : `turns off safety checks: tls, pxcSize, proxySize, backupIfUnhealthy. All are false by default`

> pxc:


> 1. size (Int) : `number of Percona XtraDB Cluster nodes. Must be 3 or 5 unless unsafeFlags.pxcSize is true`


> 2. image (String, min-length: 1) : `Percona XtraDB Cluster image to use for the nodes`


> 3. volumeSpec : storage (SizeString) : `size of the storage volume for each Percona XtraDB Cluster node, for example 6Gi`


> 4. gracePeriod (Int, default: 600, min-value: 0) : `time in seconds to wait for a Percona XtraDB Cluster node to shut down`

> proxysql:


> 1. enabled (Boolean, default: false) : `enables ProxySQL. HAProxy is the default proxy. Enable either HAProxy or ProxySQL, not both`

> pmm:


> 1. serverHost (String, min-length: 1) : `service name for monitoring`


> 2. serverUser (String, min-length: 1) : `name of pmm user`


> 3. image (String, min-length: 1) : `name of pmm image`

> backup:


> 1. storages (Object) : `storage destinations to save backups in`


> 2. schedule:


>     1. name (String, min-length: 1) : `name of backup job`


>     2. schedule (String, Cron format: `"\* \* \* \* \*"`) : `contains cron schedule format for when to run cron jobs`


>     3. retention (Object) : `how many backups to keep: type (count), count (Int) and deleteFromStorage (Boolean, default: true). Replaces the deprecated keep option`


>     4. storageName (String, min-length: 1) : `name of storage object to use`

**Response:**

{% include 'assets/fragments/api-create-cluster-response.txt' %}

## List Percona XtraDB Clusters

**Description:**

```bash
Lists all Percona XtraDB Clusters that exist in your kubernetes cluster
```

**Kubectl Command:**

```bash
kubectl get pxc
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters?limit=500
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XGET "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters?limit=500" \
            -H "Accept: application/json;as=Table;v=v1;g=meta.k8s.io,application/json;as=Table;v=v1beta1;g=meta.k8s.io,application/json" \
            -H "Authorization: Bearer $KUBE_TOKEN"
```

**Request Body:**

```bash
None
```

**Response:**

??? example

    --8<-- "cli/api-list-cluster-response-json.md"

## Get status of Percona XtraDB Cluster

**Description:**

```bash
Gets all information about the specified Percona XtraDB Cluster
```

**Kubectl Command:**

```bash
kubectl get pxc/cluster1 -o json
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XGET "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1" \
            -H "Accept: application/json" \
            -H "Authorization: Bearer $KUBE_TOKEN"
```

**Request Body:**

```bash
None
```

**Response:**

{% include 'assets/fragments/api-get-status-of-cluster-response.txt' %}

## Scale up/down Percona XtraDB Cluster

**Description:**

```bash
Increase or decrease the size of the Percona XtraDB Cluster nodes to fit the
current high availability needs
```

**Kubectl Command:**

```bash
kubectl patch pxc cluster1 --type=merge --patch '{
"spec": {"pxc":{ "size": 5 }
}}'
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPATCH "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1" \
            -H "Authorization: Bearer $KUBE_TOKEN" \
            -H "Content-Type: application/merge-patch+json" \
            -H "Accept: application/json" \
            -d '{
                  "spec": {"pxc":{ "size": 5 }
                  }}'
```

**Request Body:**

??? example

    --8<-- "cli/api-scale-cluster-request-json.md"

**Input:**

> **spec**:

> pxc


> 1. size (Int) : `number of Percona XtraDB Cluster nodes to scale to. Must be 3 or 5 unless unsafeFlags.pxcSize is true`

**Response:**

{% include 'assets/fragments/api-scale-cluster-response.txt' %}

## Update Percona XtraDB Cluster image

**Description:**

```bash
Change the image of Percona XtraDB Cluster containers inside the cluster
```

!!! note

    Set `spec.upgradeOptions.apply` to `disabled` before you change the image manually. Otherwise, the Operator's automatic version update replaces your image with the one the Version Service recommends.

**Kubectl Command:**

```bash
kubectl patch pxc cluster1 --type=merge --patch '{
"spec": {"pxc":{ "image": "percona/percona-xtradb-cluster:{{ pxc84recommended }}" }
}}'
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPATCH "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusters/cluster1" \
            -H "Authorization: Bearer $KUBE_TOKEN" \
            -H "Accept: application/json" \
            -H "Content-Type: application/merge-patch+json" \
            -d '{
              "spec": {"pxc":{ "image": "percona/percona-xtradb-cluster:{{ pxc84recommended }}" }
              }}'
```

**Request Body:**

{% include 'assets/fragments/api-update-cluster-image-request.txt' %}

**Input:**

> **spec**:

> pxc:


> 1. image (String, min-length: 1) : `Percona XtraDB Cluster image to update to`

**Response:**

{% include 'assets/fragments/api-update-cluster-image-response.txt' %}

<a name="pass-custom-mycnf-during-the-creation-of-percona-xtradb-cluster"></a>

## Pass custom my.cnf to Percona XtraDB Cluster

**Description:**

```bash
Create a ConfigMap with the contents of the my.cnf file. The Operator passes
it to the Percona XtraDB Cluster containers. The ConfigMap name must be
<cluster-name>-pxc. For a running cluster, SmartUpdate (the default) and
RollingUpdate restart the Pods to apply configuration changes. With OnDelete,
delete the Pods manually one at a time, waiting for each to become ready
before deleting the next
```

**Kubectl Command:**

```bash
kubectl create configmap cluster1-pxc --from-file=my.cnf
```

**my.cnf (Contains mysql configuration):**

```text
[mysqld]
max_connections=250
```

**URL:**

```bash
https://$API_SERVER/api/v1/namespaces/pxc/configmaps
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPOST "https://$API_SERVER/api/v1/namespaces/pxc/configmaps" \
            -H "Accept: application/json" \
            -H "Authorization: Bearer $KUBE_TOKEN" \
            -d '{"apiVersion":"v1","data":{"my.cnf":"[mysqld]\nmax_connections=250\n"},"kind":"ConfigMap","metadata":{"name":"cluster1-pxc"}}' \
            -H "Content-Type: application/json"
```

**Request Body:**

??? example

    --8<-- "cli/api-pass-config-to-cluster-request-json.md"

**Input:**

> 
> 1. data (Object {filename : contents(String, min-length:0)}): `contains filenames to create in config map and its contents`


> 2. metadata: name(String, min-length: 1) : `name of the ConfigMap. Must be <cluster-name>-pxc`


> 3. kind (String): `type of object to create`

**Response:**

??? example

    --8<-- "cli/api-pass-config-to-cluster-response-json.md"

## Backup Percona XtraDB Cluster

**Description:**

```bash
Takes a backup of the Percona XtraDB Cluster containers data to be able to
recover from disasters or make a roll-back later
```

**Kubectl Command:**

```bash
kubectl apply -f percona-xtradb-cluster-operator/deploy/backup/backup.yaml
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusterbackups
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPOST "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusterbackups" \
            -H "Accept: application/json" \
            -H "Content-Type: application/json" \
            -d "@backup.json" -H "Authorization: Bearer $KUBE_TOKEN"
```

**Request Body (backup.json):**

??? example

    --8<-- "cli/api-backup-cluster-request-json.md"

**Input:**


1. **metadata**:

> name(String, min-length:1) : `name of backup to create`


2. **spec**:

> 
>     1. pxcCluster(String, min-length:1) : `name of Percona XtraDB Cluster`


>     2. storageName(String, min-length:1) : `name of storage claim to use`

**Response:**

??? example

    --8<-- "cli/api-backup-cluster-response-json.md"

## Restore Percona XtraDB Cluster

**Description:**

```bash
Restores Percona XtraDB Cluster data to an earlier version to recover from a
problem or to make a roll-back
```

**Kubectl Command:**

```bash
kubectl apply -f percona-xtradb-cluster-operator/deploy/backup/restore.yaml
```

**URL:**

```bash
https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusterrestores
```

**Authentication:**

```bash
Authorization: Bearer $KUBE_TOKEN
```

**cURL Request:**

```bash
curl -k -v -XPOST "https://$API_SERVER/apis/pxc.percona.com/v1/namespaces/pxc/perconaxtradbclusterrestores" \
            -H "Accept: application/json" \
            -H "Content-Type: application/json" \
            -d "@restore.json" \
            -H "Authorization: Bearer $KUBE_TOKEN"
```

**Request Body (restore.json):**

??? example

    --8<-- "cli/api-restore-cluster-request-json.md"

**Input:**


1. **metadata**:

> name(String, min-length:1): `name of restore to create`


2. **spec**:

> 
>     1. pxcCluster(String, min-length:1) : `name of Percona XtraDB Cluster`


>     2. backupName(String, min-length:1) : `name of backup to restore from`

**Response:**

??? example

    --8<-- "cli/api-restore-cluster-response-json.md"
