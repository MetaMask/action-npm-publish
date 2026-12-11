#!/usr/bin/env bash

# Selects the packages to release, and packs them into `$TARBALLS_DIRECTORY`
# with `yarn pack`. The dry run runs this script, and uploads the tarballs as an
# artifact for the job that publishes them.
#
# The packages are the ones whose `version` differs from the version in a base
# commit (see `select.sh`). It's an error if there are none, because a release
# commit always releases a package, and packing everything instead could
# release packages that nobody meant to release.
#
# The tarballs are named `<name>-<version>.tgz`, where the `/` in scoped package
# names is replaced with `-`. `$TARBALLS_DIRECTORY` must be empty or not exist,
# so that tarballs from an earlier step can't end up in the output.
#
# Run `sanitize.sh` before this script, so that Yarn doesn't load any
# configuration from the repository, and lifecycle scripts are removed from the
# manifests.

set -e
set -o pipefail

if [ "$RUNNER_DEBUG" = "1" ]; then
  set -x
fi

script_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd -P )

# Prints the section of a changelog (`$1`) for a version (`$2`), without the
# heading. The heading is `## [<version>]`, optionally followed by a date, like
# the changelogs from `auto-changelog`, or `## <version>`. Prints nothing if
# there is no such section.
extract_changelog() {
  awk -v version="$2" '
    # A level 2 heading starts a section. If we are already in the section for
    # the version, this is the next one, so we are done.
    /^## / {
      if (in_section) {
        exit
      }

      # Get the version from the heading: remove the "## ", the "[" if there is
      # one, and everything from the "]" or the space after the version (e.g.,
      # the date).
      heading = substr($0, 4)
      sub(/^\[/, "", heading)
      sub(/[] ].*$/, "", heading)

      if (heading == version) {
        in_section = 1
      }

      next
    }

    # Print the lines in the section, but skip the blank lines before the first
    # line with content.
    in_section {
      if ($0 != "") {
        has_content = 1
      }

      if (has_content) {
        print
      }
    }
  ' "$1"
}

# shellcheck source=scripts/environment.sh
source "$script_path/environment.sh"

IFS='.' read -r yarn_major yarn_minor _ <<< "$(yarn --version)"
if [[ "$yarn_major" -lt 4 || ( "$yarn_major" -eq 4 && "$yarn_minor" -lt 16 ) ]]; then
  echo "::error::Yarn version 4.16.0 or higher is required. Detected version: $(yarn --version)."
  exit 1
fi

selected="$("$script_path/select.sh")"
if [[ -z "$selected" ]]; then
  echo "::error::No packages to release: no package has a version that differs from the base commit."
  exit 1
fi

mapfile -t locations <<< "$selected"

# The tarballs are uploaded and published as they are, so the directory must not
# contain anything that an earlier step in the job put there.
output_directory="${TARBALLS_DIRECTORY:?}"
if [[ -d "$output_directory" && -n "$(ls -A "$output_directory")" ]]; then
  echo "::error::The output directory \"$output_directory\" is not empty."
  exit 1
fi

mkdir -p "$output_directory"
output_directory="$(cd "$output_directory" && pwd -P)"

# `yarn pack` prints the paths of the files it packs, which come from the build,
# so workflow commands are turned off while it runs, and a line that starts with
# `::` is not a command for the runner. They are turned on again before the
# script exits, even if `yarn pack` fails.
token="$(openssl rand -hex 16)"

# The packages are an output of the step, keyed by name, in the shape that
# `MetaMask/action-publish-release` uses.
packages='{}'

for location in "${locations[@]}"; do
  name="$(jq --raw-output '.name' "$location/package.json")"
  version="$(jq --raw-output '.version' "$location/package.json")"
  packages="$(jq --compact-output \
    --arg name "$name" \
    --arg path "$location" \
    --arg version "$version" \
    '.[$name] = { name: $name, path: $path, version: $version }' <<< "$packages")"

  echo "::group::Packing $name"
  echo "::stop-commands::${token}"

  status=0
  (cd "$location" && yarn pack --out "$output_directory/%s-%v.tgz") || status=$?

  echo "::${token}::"
  echo "::endgroup::"

  if [[ "$status" -ne 0 ]]; then
    echo "::error::Failed to pack $name."
    exit "$status"
  fi

  # The changelog entry is written next to the tarball, for the report of the
  # dry run. It's not part of the tarball, and it's not uploaded.
  if [[ -f "$location/CHANGELOG.md" ]]; then
    changelog="$(extract_changelog "$location/CHANGELOG.md" "$version")"
    if [[ -n "$changelog" ]]; then
      file_name="${name#@}"
      printf '%s\n' "$changelog" > "$output_directory/${file_name//\//-}-${version}.changelog.md"
    fi
  fi
done

if [[ -n "$GITHUB_OUTPUT" ]]; then
  echo "packages=$(jq --compact-output --null-input --argjson packages "$packages" '{ packages: $packages }')" >> "$GITHUB_OUTPUT"
fi

echo "Notice: Packed ${#locations[@]} package(s) to $output_directory."
