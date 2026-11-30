#!/usr/bin/env bash

set -e
set -o pipefail

if [ "$RUNNER_DEBUG" = "1" ]; then
  set -x
fi

script_path=$( cd "$(dirname "${BASH_SOURCE[0]}")" ; pwd -P )

if [[ -n "$GITHUB_SHA" && -n "$GITHUB_REPOSITORY" ]]; then
  pr_url=$(gh api "/repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/pulls" \
    --jq '.[0].html_url // empty' 2>/dev/null || true)

  if [[ -n "$pr_url" ]]; then
    echo "Notice: Releasing via pull request: $pr_url"
  fi

  # Used by the script that publishes tarballs, for its release details.
  export PULL_REQUEST_URL="$pr_url"
fi

"$script_path/publish.sh"
