#!/usr/bin/env bash

# Compares each tarball in `$TARBALLS_DIRECTORY` to the latest published version
# of its package with `npm diff`, for the review of a dry run. The full diff is
# written next to the tarball as `<name>-<version>.diff`, and the files that
# changed are listed in the log and in the job summary.
#
# The report is only for review, so a package that can't be compared (e.g.,
# because of a network error) gets a warning instead of failing the dry run.
#
# Run this script after `publish.sh`, which checks that the name and the version
# in each tarball are safe to print.

if [ "$RUNNER_DEBUG" = "1" ]; then
  set -x
fi

set -e
set -o pipefail

directory="$(cd "${TARBALLS_DIRECTORY:?}" && pwd -P)"

# Prints a field of the manifest in a tarball (`$1`), using a `jq` filter (`$2`).
read_manifest() {
  tar -xzOf "$1" package/package.json | jq --raw-output "$2"
}

# Prints the latest published version of a package (`$1`), or nothing if it has
# never been published. Note that we're `cd`ing into /tmp before running `npm`
# to avoid any issues with Corepack detecting Yarn.
get_latest_version() {
  (cd /tmp && npm view "$1" --workspaces false --json 2>/dev/null | jq --raw-output '.version // empty') || true
}

# Appends the arguments to the job summary, if there is one.
summary() {
  if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
    printf -- '%s\n' "$@" >> "$GITHUB_STEP_SUMMARY"
  fi
}

shopt -s nullglob
tarballs=("$directory"/*.tgz)

if [[ ${#tarballs[@]} -gt 0 ]]; then
  summary '---' '' '## Changes since the latest version' ''
fi

for tarball in "${tarballs[@]}"; do
  name="$(read_manifest "$tarball" '.name')"
  version="$(read_manifest "$tarball" '.version')"
  diff_path="${tarball%.tgz}.diff"

  summary "### ${name}@${version}" ''

  latest="$(get_latest_version "$name")"
  if [[ -z "$latest" ]]; then
    echo "Notice: ${name} has not been published before, so there is nothing to compare it to."
    summary 'This package has not been published before, so there is nothing to compare it to.' ''
    continue
  fi

  if ! files="$(cd /tmp && npm diff --ignore-scripts --diff-name-only --diff="${name}@${latest}" --diff="$tarball")" \
    || ! (cd /tmp && npm diff --ignore-scripts --diff="${name}@${latest}" --diff="$tarball") > "$diff_path"; then
    rm -f "$diff_path"
    echo "::warning::${name}@${version} could not be compared to ${latest}."
    summary "This package could not be compared to \`${latest}\`." ''
    continue
  fi

  count="$(grep -c . <<< "$files" || true)"

  echo "::group::Files changed in ${name}@${version} since ${latest} (${count})"
  echo "$files"
  echo "::endgroup::"

  if [[ "$count" -eq 0 ]]; then
    summary "No files changed since \`${latest}\`." ''
  else
    summary "#### Files changed since \`${latest}\` (${count})" '' '```' "$files" '```' ''
  fi
done
