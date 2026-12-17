#!/bin/sh
# Print lychee arguments for Operator versions that are not released yet.
#
# The docs link to a version before its release exists:
# - feature pages link to its release notes before the release notes PR is merged;
# - after {{ release }} is bumped, GitHub links to v{{ release }} point to a tag
#   that doesn't exist yet.
#
# A version counts as unreleased when it has no vX.Y.Z tag in the Operator repo
# and it is one of:
# - the release in variables.yml;
# - a version with a release-X.Y.Z branch in the Operator repo, such as a hotfix;
# - the next patch, minor or major version after the latest tag.
# Other untagged versions, such as typos, are checked as usual and fail.
#
# For each unreleased version, links to its missing release notes file are
# skipped, and GitHub links to its tag are checked against the release-X.Y.Z
# branch if it exists, otherwise against main. Links to the pxc-operator-X.Y.Z
# tag in percona-docker are checked against its main branch.
#
# In GitHub Actions the arguments go to the "args" step output, with a notice
# for each skipped link. Elsewhere they are printed to stdout.
set -eu

root=$(git rev-parse --show-toplevel)
cd "$root"

repo=percona/percona-xtradb-cluster-operator
url=https://github.com/$repo.git
# Images are built from this repo and tagged pxc-operator-X.Y.Z at release.
docker_repo=percona/percona-docker
rn_dir=docs/ReleaseNotes
rn_prefix=Kubernetes-Operator-for-PXC-RN
semver='[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*'

notice() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then
    printf '::notice title=Docs links::%s\n' "$1"
  else
    printf '%s\n' "$1" >&2
  fi
}

# Fail if the Operator repo can't be read: set -e stops on a failed assignment.
tag_refs=$(git ls-remote --tags --refs "$url" 'v*')
head_refs=$(git ls-remote --heads "$url" 'release-*')
tags=$(printf '%s\n' "$tag_refs" | sed -n "s#.*refs/tags/v\($semver\)\$#\1#p" | sort -V)
if [ -z "$tags" ]; then
  echo "unreleased-versions: cannot read the release tags of $repo" >&2
  exit 1
fi
latest=$(printf '%s\n' "$tags" | tail -n 1)
branches=$(printf '%s\n' "$head_refs" | sed -n "s#.*refs/heads/release-\($semver\)\$#\1#p")
release=$(sed -n "s/^release:[[:space:]]*[\"']*\($semver\).*/\1/p" variables.yml)
next=$(printf '%s\n' "$latest" | awk -F. '{ printf "%d.%d.%d\n%d.%d.0\n%d.0.0\n", $1, $2, $3 + 1, $1, $2 + 1, $1 + 1 }')
candidates=$(printf '%s\n%s\n%s\n' "$release" "$branches" "$next" | sort -uV)

linked=$(grep -rhoE --include='*.md' --exclude-dir=.git "${rn_prefix}[0-9]+\.[0-9]+\.[0-9]+\.md" . | sed -E "s/^${rn_prefix}//; s/\.md$//" | sort -u)

args=""
for v in $(printf '%s\n%s\n' "$release" "$linked" | sort -uV); do
  if printf '%s\n' "$tags" | grep -qxF "$v"; then continue; fi
  if ! printf '%s\n' "$candidates" | grep -qxF "$v"; then continue; fi
  re=$(printf '%s' "$v" | sed 's/\./\\./g')
  if [ ! -f "$rn_dir/$rn_prefix$v.md" ]; then
    args="$args --exclude '/${rn_dir}/${rn_prefix}${re}\.md(#.*)?\$'"
    notice "Skipped links to $rn_dir/$rn_prefix$v.md: version $v is not released and its release notes aren't merged yet."
  fi
  ref=main
  if printf '%s\n' "$branches" | grep -qxF "$v"; then ref=release-$v; fi
  args="$args --remap '^https://(github\.com/$repo/(?:blob|tree|raw)|raw\.githubusercontent\.com/$repo)/v${re}(/|\$) https://\${1}/${ref}\${2}'"
  args="$args --remap '^https://github\.com/$docker_repo/(blob|tree)/pxc-operator-${re}(/|\$) https://github.com/$docker_repo/\${1}/main\${2}'"
  args="$args --exclude '^https://github\.com/$repo/releases/tag/v${re}\$'"
  notice "Checked GitHub links to v$v against the $ref branch of $repo, and links to pxc-operator-$v against the main branch of $docker_repo: the tags don't exist yet."
done

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'args=%s\n' "$args" >> "$GITHUB_OUTPUT"
else
  printf '%s\n' "$args"
fi
