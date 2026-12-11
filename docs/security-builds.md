# Operator security builds

!!! note "Version added: [1.21.0](ReleaseNotes/Kubernetes-Operator-for-PXC-RN1.21.0.md)"

The Operator has access to your cluster's credentials and other sensitive configuration. A vulnerability in the Operator image is a path to that data, even when your Percona XtraDB Cluster is fully patched. Security builds close that gap on a release you already run, without waiting for the next Operator version.

This page covers patching your current Operator version. To move to a newer Operator version, see [Upgrade the Operator and CRD](update-operator.md).

## Understand a security build

A security build is a new Operator image that fixes a High or Critical vulnerability in a release you already run.

Each Operator release gets a dedicated security branch (for example, `security/1.21.0`), created from that release the first time a security build runs. Every later build starts from this same branch, so earlier fixes carry forward.

A scan of the Operator image runs every week. When it finds a High or Critical Common Vulnerabilities and Exposures (CVE) in a Go dependency, the Go version, or a library that ships with Go, the build moves the affected dependency or toolchain to a version that includes the fix.

Before a fix reaches you, the build goes through these checks:

* A second scan of the candidate image, followed by a pull request for review
* A rebuild from the merged commit, so the published image matches the reviewed source
* A final Trivy scan and the Operator end-to-end (E2E) test suite

A security build rebuilds **only the Operator image**. Percona XtraDB Cluster, HAProxy, ProxySQL, Percona XtraBackup, and the other component images stay on the versions from the original release. Vulnerabilities in those images are outside a security build.

## Read the image tags

Each release is published with these tags. The following table uses version `1.21.0`. Later releases follow the same pattern:

| Tag | What it points to | When to use |
| --- | --- | --- |
| `1.21.0` | The original release image. This is the default tag. | Use this tag for a standard deployment or upgrade. |
| `1.21.0-1` | The same release image, published with a numbered tag. | Use this tag when you want the release image and a fixed digest. |
| `1.21.0-2`, `1.21.0-3`, and later numbers | Security builds for the original release. They stay on Operator 1.21.0. Each numbered tag is a separate, immutable image. The first security build is `1.21.0-2`. | Use a numbered tag when you want a specific security build and you need that choice to stay fixed. |
| `1.21.0-latest` | The newest image for this release. This tag is mutable. It moves from `1.21.0-2` to `1.21.0-3` and so on. | Use this tag when you want the newest image for this release and you are ready for the tag to move. A digest names one image. A digest you copy from this tag today still names that image after the tag moves. |

The [list of certified images](images.md) shows the original release tag. The [Version Service](update-automatic.md) answers for that release version and does not list numbered security-build tags. Look up digests for those tags (`1.21.0-2`, `1.21.0-3`, and later) on [Docker Hub :octicons-link-external-16:](https://hub.docker.com/r/percona/percona-xtradb-cluster-operator/tags).

## Switch to a security build

Patch the Operator Deployment and set the image to the security tag you chose. This example uses `1.21.0-2`. Replace that tag with the one you picked.

```bash
kubectl patch deployment percona-xtradb-cluster-operator \
  -n <namespace> \
  -p '{"spec":{"template":{"spec":{"containers":[{"name":"percona-xtradb-cluster-operator","image":"percona/percona-xtradb-cluster-operator:1.21.0-2"}]}}}}'
```

You stay on Operator 1.21.0. Leave the Custom Resource Definitions and the database Custom Resource unchanged. The Operator Pod restarts. The database Pods keep running.

If you installed the Operator with Helm, the Deployment name is `<release-name>-pxc-operator`. For the `my-op` release in the [Helm installation](helm.md), that name is `my-op-pxc-operator`. Use that name in the command. A later `helm upgrade` replaces this image unless you set `image` to the same value, for example `--set image=percona/percona-xtradb-cluster-operator:1.21.0-2`.

This procedure works on every [supported platform](System-Requirements.md#supported-platforms) when you installed the Operator with Helm or by applying the manifests.

On OpenShift, the certified Operator and Operator Lifecycle Manager (OLM) bundles do not include security builds yet. If you installed through one of those bundles, keep the image the bundle provides.

## Follow the security build lifecycle

Security builds for a release continue until the next Operator release. Security builds for 1.21.0 stop when Operator 1.22.0 is released. Those images stay available and keep the same digest.

After Operator 1.22.0 is released, new fixes land in security builds for 1.22.0.

## See also

* [Upgrade the Operator and CRD](update-operator.md)
* [Percona certified images](images.md)
