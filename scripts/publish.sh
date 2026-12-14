#!/usr/bin/env bash

# Publishes the tarballs in `$TARBALLS_DIRECTORY`, which the dry run packed in
# an earlier job. No checkout and no Yarn is needed, and no code from the
# repository runs: the tarballs are published as they are with
# `npm stage publish --ignore-scripts`.
#
# The tarballs come from another job. The action downloads them by the ID of the
# artifact that the dry run uploaded them to, so they are the tarballs that the
# dry run packed. They are only published if:
#
# 1. They don't change where they are published to: `publishConfig` may only
#    set `access` and `registry`, and `registry` must be
#    `https://registry.npmjs.org`.
# 2. The name and the version match a conservative pattern (narrower than what
#    npm accepts), because they are printed to the log and to the job summary,
#    so they can't have whitespace or control characters.
#
# Nothing else is checked. The dry run only packs packages that are not
# private and have a version, from a checkout with the manifests from Git.
#
# Packages that are not published, because of a dry run, are reported for
# review instead: the checksum, the files in each tarball, and the files that
# changed since the latest published version.

set -e
set -o pipefail

if [ "$RUNNER_DEBUG" = "1" ]; then
  set -x
fi

registry="https://registry.npmjs.org/"
name_pattern='^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*$'
version_pattern='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'

script_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd -P )
directory="$(cd "${TARBALLS_DIRECTORY:?}" && pwd -P)"

# Prints a field of the manifest in a tarball (`$1`), using a `jq` filter (`$2`).
read_manifest() {
  tar -xzOf "$1" package/package.json | jq --raw-output "$2"
}

# Runs `npm` with the arguments. Note that we're `cd`ing into /tmp before
# running `npm` to avoid any issues with Corepack detecting Yarn.
run_npm() {
  (cd /tmp && npm "$@")
}

# Prints the latest published version of a package (`$1`), or nothing if it has
# never been published.
get_latest_version() {
  (run_npm view "$1" --workspaces false --json 2>/dev/null | jq --raw-output '.version // empty') || true
}

# Succeeds if the package (`$1`) has never been published.
is_new_package() {
  [[ -z "$(get_latest_version "$1")" ]]
}

# Prints text from a tarball (`$1`), e.g., the paths of the files in it, to the
# log, with workflow commands turned off, so a line that starts with `::` is not
# a command for the runner.
print_untrusted() {
  local token
  token="$(openssl rand -hex 16)"

  echo "::stop-commands::${token}"
  echo "$1"
  echo "::${token}::"
}

# Appends a collapsed section to the job summary, with a title (`$1`, which may
# contain HTML) and a code block with the contents (`$2`), optionally with a
# language for syntax highlighting (`$3`).
#
# The contents may come from a tarball, e.g., the paths of the files in it. A
# code block only ends at a line that starts with at least as many backticks as
# the fence that opened it, so the fence is made longer than any run of
# backticks in the contents.
add_summary_details() {
  local fence='```'
  while [[ "$2" == *"$fence"* ]]; do
    fence+='`'
  done

  if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
    {
      echo "<details>"
      echo "<summary>$1</summary>"
      echo
      echo "${fence}${3:-}"
      echo "$2"
      echo "$fence"
      echo
      echo "</details>"
      echo
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

# Prints what is released (`name@version` for each package in the arguments), to
# the log and to the top of the job summary, with a link to the pull request if
# there is one. Packages in `new_packages` have never been published, which the
# action can't do, so they get a warning above everything else.
report_release() {
  local packages=("$@")

  local list
  printf -v list '%s, ' "${packages[@]}"
  if [[ "$DRY_RUN" = "true" ]]; then
    echo "Notice: Dry run of ${#packages[@]} package(s): ${list%, }."
  else
    echo "Notice: Publishing ${#packages[@]} package(s): ${list%, }."
  fi

  if [[ ${#new_packages[@]} -gt 0 ]]; then
    printf -v list '%s, ' "${new_packages[@]}"
    echo "::warning::These packages have not been published before: ${list%, }. Publish them manually, and configure OIDC for them, before approving the release."
  fi

  if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
    {
      if [[ ${#new_packages[@]} -gt 0 ]]; then
        echo "> [!WARNING]"
        echo "> These packages have not been published before, and the action can't publish them. [Publish them manually, and configure OIDC for them](https://app.notion.com/p/metamask-consensys/NPM-publishing-with-OIDC-374f86d67d68805583e9f824ff5ff18e#374f86d67d6880a7918dd47dccf9a7a2), before approving the release:"
        echo ">"
        printf -- "> - \`%s\`\n" "${new_packages[@]}"
        echo
      fi

      echo "## Release details"
      echo

      if [[ -n "$PULL_REQUEST_URL" ]]; then
        echo "**Pull request:** ${PULL_REQUEST_URL}"
        echo
      fi

      echo "**Packages (${#packages[@]}):**"
      echo
      printf -- "- \`%s\`\n" "${packages[@]}"
      echo
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

# Prints the files in a diff from `npm diff` (`$1`), sorted by path, each with
# its status: `+` if it was added, `-` if it was deleted, and `!` if it was
# modified. In a `diff` code block, GitHub shows these lines in green, red, and
# orange.
list_changes() {
  # The path is the first half of "<path> b/<path>", which starts after the 13
  # characters of "diff --git a/".
  awk '
    function flush() { if (path != "") print status, path }
    /^diff --git a\// { flush(); path = substr($0, 14, (length($0) - 16) / 2); status = "!" }
    /^new file mode/ { status = "+" }
    /^deleted file mode/ { status = "-" }
    END { flush() }
  ' "$1" | sort -k 2
}

# Compares a package that is not published to its latest published version with
# `npm diff`, and prints the files that were added, modified, or deleted to the
# log and to the job summary. The full diff is written next to the tarball as
# `<name>-<version>.diff`, and uploaded with the report of the dry run. The
# comparison is only for review, so if it fails (e.g., because of a network
# error), there is a warning instead of an error.
report_changes() {
  local tarball="$1"
  local name="$2"
  local version="$3"
  local diff_path="${tarball%.tgz}.diff"

  local latest_version
  latest_version="$(get_latest_version "$name")"

  if [[ -z "$latest_version" ]]; then
    if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
      printf -- 'This package has not been published before, so there are no changes to show.\n\n' >> "$GITHUB_STEP_SUMMARY"
    fi
    return
  fi

  if ! run_npm diff --ignore-scripts --diff="${name}@${latest_version}" --diff="$tarball" > "$diff_path"; then
    rm -f "$diff_path"
    echo "::warning::${name}@${version} could not be compared to ${latest_version}."
    if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
      printf -- "This package could not be compared to \`%s\`.\n\n" "$latest_version" >> "$GITHUB_STEP_SUMMARY"
    fi
    return
  fi

  local files
  files="$(list_changes "$diff_path")"

  if [[ -z "$files" ]]; then
    if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
      printf -- "No files changed since \`%s\`.\n\n" "$latest_version" >> "$GITHUB_STEP_SUMMARY"
    fi
  else
    local added
    local modified
    local deleted
    added="$(grep -c '^+ ' <<< "$files" || true)"
    modified="$(grep -c '^! ' <<< "$files" || true)"
    deleted="$(grep -c '^- ' <<< "$files" || true)"
    local counts="${added} added, ${modified} modified, ${deleted} deleted"
    add_summary_details "Files changed since <code>${latest_version}</code> (${counts})" "$files" diff
  fi
}

# Adds the changelog entry of a package to the job summary, if the dry run
# wrote one next to the tarball (`<name>-<version>.changelog.md`, see
# `pack.sh`). It's shown as a code block, so that nothing in it is rendered
# (e.g., HTML, or mentions), and it's cut off if it's very long, because a job
# summary can't be larger than 1 MiB.
report_changelog() {
  local changelog_path="${1%.tgz}.changelog.md"

  if [[ ! -f "$changelog_path" ]]; then
    return
  fi

  local changelog
  changelog="$(head -c 20000 "$changelog_path")"
  if [[ "$(wc -c < "$changelog_path")" -gt 20000 ]]; then
    changelog+=$'\n\n[…cut off]'
  fi

  add_summary_details "Changelog" "$changelog" markdown
}

# Prints the contents of a package that is not published, so they can be
# reviewed: the checksum and integrity of the tarball, and the files in it, to
# the log and to the job summary.
report_package() {
  local tarball="$1"
  local name="$2"
  local version="$3"

  # Separates the package from the one before it in the job summary.
  if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
    printf -- '---\n\n' >> "$GITHUB_STEP_SUMMARY"
  fi

  local checksum
  local integrity

  checksum="$(shasum -a 1 "$tarball" | cut -d' ' -f1)"
  integrity="sha512-$(openssl dgst -sha512 -binary "$tarball" | openssl base64 -A)"

  if [[ -n "$GITHUB_STEP_SUMMARY" ]]; then
    {
      echo "### ${name}@${version}"
      echo
      echo "- Checksum: \`$checksum\`"
      echo "- Integrity: \`$integrity\`"
      echo
    } >> "$GITHUB_STEP_SUMMARY"
  fi

  # Directories are left out, and so is the `package/` that every path starts
  # with.
  local files
  local count
  files="$(tar -tzf "$tarball" | grep -v '/$' | sed 's,^package/,,' | sort || true)"
  count="$(grep -c . <<< "$files" || true)"

  echo "::group::Files in ${name}@${version} (${count})"
  print_untrusted "$files"
  echo "::endgroup::"

  add_summary_details "Files (${count})" "$files"
  report_changes "$tarball" "$name" "$version"
  report_changelog "$tarball"
}

shopt -s nullglob
tarballs=("$directory"/*.tgz)

if [[ ${#tarballs[@]} -eq 0 ]]; then
  echo "::error::No tarballs found in \"$directory\"."
  exit 1
fi

has_invalid_tarballs="false"

for tarball in "${tarballs[@]}"; do
  if ! tar -xzOf "$tarball" package/package.json | jq --exit-status \
    --arg name_pattern "$name_pattern" \
    --arg version_pattern "$version_pattern" '
    (.name | type == "string" and test($name_pattern))
    and (.version | type == "string" and test($version_pattern))
    and ((.publishConfig // {}) | type == "object"
      and (keys - ["access", "registry"] | length == 0)
      and ((.registry // "https://registry.npmjs.org/") | IN("https://registry.npmjs.org", "https://registry.npmjs.org/")))
  ' > /dev/null; then
    # The file name has the name of the package, so it is quoted.
    echo "::error::A tarball can't be published: $(printf '%q' "$(basename "$tarball")"). It needs a \"package/package.json\" with a valid name and version, and \"publishConfig\" may only set \"access\" and \"registry\" (to \"https://registry.npmjs.org\")."
    has_invalid_tarballs="true"
  fi
done

if [[ "$has_invalid_tarballs" = "true" ]]; then
  exit 1
fi

# Find the packages that need to be published, and which of them have never been
# published before.
pending_tarballs=()
pending_packages=()
new_packages=()

for tarball in "${tarballs[@]}"; do
  name="$(read_manifest "$tarball" '.name')"
  version="$(read_manifest "$tarball" '.version')"

  # The version may have been published since the tarball was packed, e.g., by a
  # re-run of a job that failed halfway through, or while this job was waiting
  # for approval.
  needs_publish="$("$script_path/needs-publish.sh" "$name" "$version")"
  if [[ -z "$needs_publish" ]]; then
    echo "Notice: ${name}@${version} is already published. Skipping."
    continue
  fi

  pending_tarballs+=("$tarball")
  pending_packages+=("${name}@${version}")

  if is_new_package "$name"; then
    new_packages+=("${name}@${version}")
  fi
done

# The new packages are an output of the step as a JSON array, so the Slack
# message can list them.
if [[ -n "$GITHUB_OUTPUT" ]]; then
  echo "new-packages=$(jq --compact-output --null-input '$ARGS.positional' --args "${new_packages[@]}")" >> "$GITHUB_OUTPUT"
fi

if [[ ${#pending_packages[@]} -gt 0 ]]; then
  report_release "${pending_packages[@]}"
else
  echo "Notice: No packages need publishing."
fi

# OIDC can only be configured for a package that exists on npm, so the action
# can't publish a package that has never been published. If the release has
# one, nothing is published, so the release isn't published halfway.
if [[ "$DRY_RUN" != "true" && ${#new_packages[@]} -gt 0 ]]; then
  printf -v list '%s, ' "${new_packages[@]}"
  echo "::error::These packages have not been published before: ${list%, }. Nothing was published. Publish them once manually, configure OIDC for them, and run the job again."
  exit 1
fi

for tarball in "${pending_tarballs[@]}"; do
  name="$(read_manifest "$tarball" '.name')"
  version="$(read_manifest "$tarball" '.version')"

  # Determine how to publish. `DRY_RUN` is `true` or `false`, which is
  # validated before this script runs:
  # 1. If `DRY_RUN` is `true`, perform a dry run.
  # 2. If OIDC is not available, abort with an error. Otherwise, use OIDC to
  #    publish.
  if [[ "$DRY_RUN" = "true" ]]; then
    report_package "$tarball" "$name" "$version"
    continue
  fi

  if [[ -z "$ACTIONS_ID_TOKEN_REQUEST_URL" ]]; then
    echo "::error::OIDC is not available to publish ${name}."
    exit 1
  fi

  echo "::group::Publishing ${name}@${version}"

  flags=(--tag "$PUBLISH_NPM_TAG" --ignore-scripts --registry "$registry")
  [[ "$REPOSITORY_VISIBILITY" = "public" ]] && flags+=(--provenance)

  # Unset the auth token and use an empty user configuration, because a token
  # can interfere with OIDC publishing (see #123).
  (
    unset NODE_AUTH_TOKEN
    npm_config_userconfig=/dev/null run_npm stage publish "$tarball" "${flags[@]}"
  )

  echo "::endgroup::"
done
