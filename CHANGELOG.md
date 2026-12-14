# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [8.2.0]

### Added

- Add the changelog entry of each package to the dry run job summary ([#174](https://github.com/MetaMask/action-npm-publish/pull/174))

### Changed

- Rename the `dry-run` job of the reusable workflow to `pack`, and its name to `Pack and dry run` ([#175](https://github.com/MetaMask/action-npm-publish/pull/175))

### Fixed

- fix(slack): disable link unfurling in the approval message ([#173](https://github.com/MetaMask/action-npm-publish/pull/173))

## [8.1.0]

### Added

- Output the published packages from the action and the reusable workflow ([#170](https://github.com/MetaMask/action-npm-publish/pull/170))
  - This can be provided to `action-publish-release`'s `release-packages` input.
- Add the optional `BUILD_ENV` secret to the reusable workflow, to provide secrets to the build command ([#171](https://github.com/MetaMask/action-npm-publish/pull/171))
  - It is a JSON object of strings. Each entry is an environment variable of the build command only, values are masked, and the names that the runner uses (`GITHUB_*`, `RUNNER_*`, `ACTIONS_*`, and `INPUT_*`) are rejected.

## [8.0.0]

### Added

- Add release details and the files in each tarball to the dry run ([#156](https://github.com/MetaMask/action-npm-publish/pull/156), [#166](https://github.com/MetaMask/action-npm-publish/pull/166))
  - The job summary starts with a link to the pull request, if there is one, and the packages that are released.
  - The job summary shows the checksum and the integrity of each tarball, and the log and the job summary list the files in each tarball, so they can be reviewed before approving the release.
  - Packages that have never been published are listed in a warning at the top of the job summary, because the action can't publish them.
  - The "Approve on GitHub" button in the Slack message links to the job summary of the dry run, instead of to the top of the run.
- Add a reusable workflow that builds, packs, and publishes in separate jobs ([#165](https://github.com/MetaMask/action-npm-publish/pull/165))
  - Call it with `uses: MetaMask/action-npm-publish/.github/workflows/publish.yml@v8`. It has the `build-command`, `build-patterns`, and `npm-tag` inputs, and the optional `SLACK_WEBHOOK_URL` secret.
  - The dry run only restores the files that match `build-patterns` from the build job, and the job that publishes uses the `npm-publish` environment.

### Changed

- **BREAKING:** Pack in the dry run, and publish the tarballs it packed ([#156](https://github.com/MetaMask/action-npm-publish/pull/156))
  - With `dry-run: true`, the action packs the packages whose `version` differs from the version in the commit before the push (`github.event.before`, or the parent commit), uploads the tarballs as an artifact, and outputs its ID as `artifact-id`. It fails if no package is released.
  - The new `base` input sets the commit to compare to. It defaults to `github.event.before`, or the parent commit.
  - The action checks the `dry-run` and `npm-tag` inputs before it does anything else.
  - With `dry-run: false`, the action downloads that artifact, and publishes the tarballs with `npm stage publish --ignore-scripts`. It needs no checkout and no Yarn.
  - The new `artifact-id` input is required with `dry-run: false`. Pass the `artifact-id` output of the dry run. The artifact is downloaded by its ID, so the action fails if it was replaced under the same name since the dry run.
  - Each tarball is checked before it is published: it may only set `access` and `registry` in `publishConfig`, with the registry `https://registry.npmjs.org`.
  - The new `artifact-name` input sets the name of the artifact (`npm-tarballs` by default). The report with the diffs of a dry run is uploaded as `<artifact-name>-report`.
  - The dry run needs the project to be built, and should run in a job that did not run the build. See the README for an example.
- **BREAKING:** Require the `dry-run` input, which must be `true` or `false` ([#148](https://github.com/MetaMask/action-npm-publish/pull/148))
  - The action no longer performs a dry run when a token or OIDC isn't available. With `dry-run: false`, it fails instead.
- **BREAKING:** Prefix the Slack inputs with `slack-` ([#157](https://github.com/MetaMask/action-npm-publish/pull/157))
  - `icon-url` is now `slack-icon-url`, `username` is now `slack-username`, `subteam` is now `slack-subteam`, and `channel` is now `slack-channel`. The old names are no longer used, so they are ignored if you still set them.
- Redesign the publish notification ([#153](https://github.com/MetaMask/action-npm-publish/pull/153), [#159](https://github.com/MetaMask/action-npm-publish/pull/159), [#164](https://github.com/MetaMask/action-npm-publish/pull/164), [#167](https://github.com/MetaMask/action-npm-publish/pull/167))
- Mention the `@metamask-npm-publishers` group in the Slack message by default ([#159](https://github.com/MetaMask/action-npm-publish/pull/159))
  - `slack-subteam` now defaults to `S042S7RE4AE`. Set it to an empty string to not mention anyone.
- Compare packages with `npm diff` instead of `pkdiff` in the dry-run report ([#158](https://github.com/MetaMask/action-npm-publish/pull/158))
  - The log and the job summary list the files that were added, modified, or deleted since the latest published version, next to the files in each tarball. In the job summary, both lists are collapsed. The report artifact has a `.diff` file for each package, instead of an HTML page.
  - The dry run no longer installs anything from npm, and a package that can't be compared gets a warning instead of failing the dry run.
- Print the paths of the files in each tarball safely in the dry-run report ([#161](https://github.com/MetaMask/action-npm-publish/pull/161))
  - Workflow commands are turned off while the paths are printed to the log, and while `yarn pack` runs, which prints them too. A path that starts with `::` (e.g., after a newline in the path) can't be a command for the runner.
  - The code blocks in the job summary use a fence that is longer than any run of backticks in the paths, so a path can't end the code block.
- Publish nothing if a package in the release has never been published ([#162](https://github.com/MetaMask/action-npm-publish/pull/162))
  - With `dry-run: false`, the action used to publish the packages before the new package, and then fail. It now fails before it publishes anything, and lists all new packages.
- Remove more lifecycle scripts from packages before publishing ([#145](https://github.com/MetaMask/action-npm-publish/pull/145))
  - In addition to `prepublish`, `prepublishOnly`, `prepack`, and `postpack`, the `publish`, `postpublish`, `pack`, `prepare`, `preprepare`, and `postprepare` scripts are now removed from the published `package.json`.

### Removed

- **BREAKING:** Remove the `provenance` input ([#160](https://github.com/MetaMask/action-npm-publish/pull/160))
  - Packages from public repositories are always published with provenance. npm adds provenance by default when publishing with OIDC, so `provenance: false` didn't turn it off. Packages from private repositories are published without provenance, because npm doesn't support it for them.
- **BREAKING:** Remove the `staged-publish` input and always use staged publishing ([#154](https://github.com/MetaMask/action-npm-publish/pull/154))
  - Packages are always published with `--staged`, so they must be approved on npm before they are published.
- **BREAKING:** Remove the `npm-token` input and only publish with OIDC ([#149](https://github.com/MetaMask/action-npm-publish/pull/149))
  - With `dry-run: false`, the action fails if a package hasn't been published before, because OIDC can only be configured for an existing package. Publish new packages once yourself first.
  - `YARN_NPM_AUTH_TOKEN` is no longer kept when the action unsets the `YARN_*` variables.

### Fixed

- Install `pkdiff` with `--ignore-scripts` in the dry-run report ([#155](https://github.com/MetaMask/action-npm-publish/pull/155))

## [7.0.0]

### Added

- **BREAKING:** Sanitize Yarn configuration before publishing ([#138](https://github.com/MetaMask/action-npm-publish/pull/138))
  - Lifecycle scripts related to publishing (`prepublish`, `prepack`) are no longer run.
  - This action now assumes the following Yarn options:
    - `nodeLinker: node-modules`
    - `npmPublishRegistry: "https://registry.npmjs.org"` and/or `publishConfig.registry` set to `https://registry.npmjs.org` in `package.json`.
      - Publishing to 3rd party registries was never officially supported by this action, but is now not allowed anymore.
- **BREAKING:** Unset Yarn environment variables before running Yarn ([#139](https://github.com/MetaMask/action-npm-publish/pull/139))
  - `YARN_*` environment variables that are set outside of the action are no longer forwarded to Yarn.
- Print checksum and integrity in dry-run report ([#141](https://github.com/MetaMask/action-npm-publish/pull/141))
  - The dry-run now includes a SHA-1 checksum and SHA-512 integrity hash.

### Changed

- Add names to all composite action steps ([#136](https://github.com/MetaMask/action-npm-publish/pull/136))

## [6.5.0]

### Added

- Log pull request link in publish workflow ([#132](https://github.com/MetaMask/action-npm-publish/pull/132))

### Changed

- Bump `slackapi/slack-github-action` to `v3` ([#133](https://github.com/MetaMask/action-npm-publish/pull/133))

## [6.4.0]

### Changed

- Skip workspaces that don't need publishing ([#127](https://github.com/MetaMask/action-npm-publish/pull/127), [#128](https://github.com/MetaMask/action-npm-publish/pull/128))
  - This can improve performance and reduce logging in larger monorepos.

## [6.3.0]

### Added

- Add `dry-run` option ([#122](https://github.com/MetaMask/action-npm-publish/pull/122))
  - If omitted, it defaults to `true` if required credentials are missing, `false` otherwise. This matches current behavior.
  - When set to `false`, this will abort when authorization is missing (rather than assuming a dry run was intended, as it does today)

## [6.2.1]

### Fixed

- Unset NPM token when package is already published ([#123](https://github.com/MetaMask/action-npm-publish/pull/123))
  - This avoids an issue where Yarn may try to use the NPM token even when OIDC is available.

## [6.2.0]

### Added

- Add option to disable provenance ([#120](https://github.com/MetaMask/action-npm-publish/pull/120))

### Fixed

- Disable provenance for private repositories ([#120](https://github.com/MetaMask/action-npm-publish/pull/120))
  - Provenance is not supported for private repositories.

## [6.1.0]

### Changed

- Update the Slack message to include a link to the staged publishing instructions ([#118](https://github.com/MetaMask/action-npm-publish/pull/118))

## [6.0.0]

### Added

- **BREAKING:** Add support for NPM staged publishing ([#112](https://github.com/MetaMask/action-npm-publish/pull/112))
  - Publishing now requires OIDC, with the exception of the initial publish (which still uses an NPM token).
  - The action now uses staged publishing, meaning packages must be approved on NPM before they are published.
  - The minimum Yarn version is now `4.16.0`, and `npm` is no longer supported.
- **BREAKING:** Bump minimum Node.js version to `22.14.0` ([#113](https://github.com/MetaMask/action-npm-publish/pull/113))

## [5.3.1]

### Fixed

- Only install `pkdiff` if no token was specified ([#109](https://github.com/MetaMask/action-npm-publish/pull/109))
- Specify version for `pkdiff` ([#111](https://github.com/MetaMask/action-npm-publish/pull/111))

## [5.3.0]

### Changed

- Only enable command logging if `RUNNER_DEBUG` is set ([#94](https://github.com/MetaMask/action-npm-publish/pull/94), [#105](https://github.com/MetaMask/action-npm-publish/pull/105))

### Fixed

- Fix additions showing up as removals, and vice versa in package diff ([#98](https://github.com/MetaMask/action-npm-publish/pull/98))

## [5.2.0]

### Added

- Handle publishing of packages not on Yarn Berry with NPM ([#87](https://github.com/MetaMask/action-npm-publish/pull/87))

### Changed

- Only show packages in the dry run that need publishing ([#90](https://github.com/MetaMask/action-npm-publish/pull/90))

### Fixed

- Fix report script for unpublished packages ([#93](https://github.com/MetaMask/action-npm-publish/pull/93))
- Recognize `NPM_TOKEN` environment variable ([#87](https://github.com/MetaMask/action-npm-publish/pull/87))

## [5.1.2]

### Fixed

- Fix report script when publishing package with dash in organisation name ([#85](https://github.com/MetaMask/action-npm-publish/pull/85))

## [5.1.1]

### Fixed

- Add missing configuration for non-default Slack channel messages ([#81](https://github.com/MetaMask/action-npm-publish/pull/81))

## [5.1.0]

### Added

- Improve Dry Run Output ([#64](https://github.com/MetaMask/action-npm-publish/pull/64))
  - The dry run step now includes a detailed report about the changes in each published package. It is stored as an artifact, and a link is shared in the logs of the "Dry Run Publish" step.

### Fixed

- Fix Slack announcement for public default channel ([#73](https://github.com/MetaMask/action-npm-publish/pull/73), [#77](https://github.com/MetaMask/action-npm-publish/pull/77))
  - We have found that the Slack announcement does not work correctly for public channels when the `channel` parameter is given. The action has been updated to omit the default if no channel is specified, so that announcements to the default channel work correctly even if it is public.
  - This was originally published in v4.0.4, but this is the first v5.x release that includes this change.

## [5.0.1]

### Fixed

- Prevent workflow from failing if Slack announcement step fails ([#69](https://github.com/MetaMask/action-npm-publish/pull/69))
  - Within the context of a project, the Slack announcement message that is posted after running this workflow in dry-run mode is not crucial, and thus this change ensures that the package will still be published for real if this step fails.

## [5.0.0]

### Changed

- **BREAKING:** Disallow publishing packages with version 0.0.0 ([#63](https://github.com/MetaMask/action-npm-publish/pull/63))

### Fixed

- Fix Yarn 4 compatibility ([#65](https://github.com/MetaMask/action-npm-publish/pull/65))

## [4.0.5]

### Fixed

- Add missing configuration for non-default Slack channel messages ([#81](https://github.com/MetaMask/action-npm-publish/pull/81))

## [4.0.4]

### Fixed

- Fix action validation error ([#77](https://github.com/MetaMask/action-npm-publish/pull/77))

## [4.0.3]

### Fixed

- Fix Slack announcement for public default channel ([#73](https://github.com/MetaMask/action-npm-publish/pull/73))
  - We have found that the Slack announcement does not work correctly for public channels when the `channel` parameter is given. The action has been updated to omit the default if no channel is specified, so that announcements to the default channel work correctly even if it is public.

## [4.0.2]

### Fixed

- Prevent workflow from failing if Slack announcement step fails ([#69](https://github.com/MetaMask/action-npm-publish/pull/69))
  - Within the context of a project, the Slack announcement message that is posted after running this workflow in dry-run mode is not crucial, and thus this change ensures that the package will still be published for real if this step fails.

## [4.0.1]

### Changed

- Use tag to check latest package version ([#51](https://github.com/MetaMask/action-npm-publish/pull/51))

## [4.0.0]

### Added

- Add new input to support customising the Slack channel ([#40](https://github.com/MetaMask/action-npm-publish/pull/40))

### Removed

- **BREAKING:** Remove `target-name` option ([#44](https://github.com/MetaMask/action-npm-publish/pull/44))
  - `target-name` used to support tagging individuals in Slack announcements. This option has been replaced by a `subteam` option just for teams; tagging individuals is no longer supported

### Fixed

- Fix functionality for subteams ([#44](https://github.com/MetaMask/action-npm-publish/pull/44))
  - The `target-name` option was supposed to work for teams and individuals, but it didn't work for teams. It has been replaced by a `subteam` option which only works for teams.
- Only run final-text if slack-webhook-url is defined ([#41](https://github.com/MetaMask/action-npm-publish/pull/41))

## [3.2.0]

### Added

- Add options for customising Slack announce message ([#37](https://github.com/MetaMask/action-npm-publish/pull/37))
- Use MetaMaskBot avatar for `icon_url` in Slack message ([#36](https://github.com/MetaMask/action-npm-publish/pull/36))

### Changed

- Use Yarn rather than npm for package version comparison ([#34](https://github.com/MetaMask/action-npm-publish/pull/34))
  - This improves compatibility for projects using custom registries

## [3.1.1]

### Fixed

- Rename `YARN_NPM_TAG` to `PUBLISH_NPM_TAG` ([#32](https://github.com/MetaMask/action-npm-publish/pull/32))
  - This fixes a bug in the previous release, due to environment variables starting with `YARN_` being reserved for Yarn settings.

## [3.1.0]

### Added

- Add optional npm-tag parameter to action ([#30](https://github.com/MetaMask/action-npm-publish/pull/30))

## [3.0.0]

### Changed

- **BREAKING:** Restore Slack notification feature ([#9](https://github.com/MetaMask/action-npm-publish/pull/9), [#22](https://github.com/MetaMask/action-npm-publish/pull/22), [#23](https://github.com/MetaMask/action-npm-publish/pull/23), [#24](https://github.com/MetaMask/action-npm-publish/pull/24))
  - The action depends upon `slackapi/slack-github-action@007b2c3c751a190b6f0f040e47ed024deaa72844`. You may need to update repository or organization settings to allow this action to run.

## [2.1.1]

### Fixed

- Revert Slack announce feature ([#22](https://github.com/MetaMask/action-npm-publish/pull/22))
  - The Slack announce feature used the action `slackapi/slack-github-action`. This caused failures in repositories/organizations that use an Action allowlist, unless that action was explicitly allowed. This has been temporarily reverted so that we can properly document this requirement, and make it a breaking change.

## [2.1.0]

### Added

- Add support for Slack notification when release is pending approval ([#9](https://github.com/MetaMask/action-npm-publish/pull/9))

## [2.0.0]

### Changed

- **BREAKING:** Require Yarn v3 ([#10](https://github.com/MetaMask/action-npm-publish/pull/10))
  - If your project is using NPM or Yarn v1, you will need to upgrade it to Yarn v3.
  - If your package has a `prepack` script and is using the `node-modules` linker, you will need to ensure that the file `node_modules/.yarn-state.yml` is present before this action is invoked.
- Use Yarn for publishing rather than npm ([#10](https://github.com/MetaMask/action-npm-publish/pull/10))

## [1.2.0]

### Added

- Add support for monorepos ([#5](https://github.com/MetaMask/action-npm-publish/pull/5))

## [1.1.0]

### Added

- Add ability to execute in dry-run mode by omitting `npm-token` ([#4](https://github.com/MetaMask/action-publish-release/pull/4))

## [1.0.0]

### Changed

- Initial release ([#1](https://github.com/MetaMask/action-npm-publish/pull/1))

[Unreleased]: https://github.com/MetaMask/action-npm-publish/compare/v8.2.0...HEAD
[8.2.0]: https://github.com/MetaMask/action-npm-publish/compare/v8.1.0...v8.2.0
[8.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v8.0.0...v8.1.0
[8.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v7.0.0...v8.0.0
[7.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.5.0...v7.0.0
[6.5.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.4.0...v6.5.0
[6.4.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.3.0...v6.4.0
[6.3.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.2.1...v6.3.0
[6.2.1]: https://github.com/MetaMask/action-npm-publish/compare/v6.2.0...v6.2.1
[6.2.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.1.0...v6.2.0
[6.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v6.0.0...v6.1.0
[6.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v5.3.1...v6.0.0
[5.3.1]: https://github.com/MetaMask/action-npm-publish/compare/v5.3.0...v5.3.1
[5.3.0]: https://github.com/MetaMask/action-npm-publish/compare/v5.2.0...v5.3.0
[5.2.0]: https://github.com/MetaMask/action-npm-publish/compare/v5.1.2...v5.2.0
[5.1.2]: https://github.com/MetaMask/action-npm-publish/compare/v5.1.1...v5.1.2
[5.1.1]: https://github.com/MetaMask/action-npm-publish/compare/v5.1.0...v5.1.1
[5.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v5.0.1...v5.1.0
[5.0.1]: https://github.com/MetaMask/action-npm-publish/compare/v5.0.0...v5.0.1
[5.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.5...v5.0.0
[4.0.5]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.4...v4.0.5
[4.0.4]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.3...v4.0.4
[4.0.3]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.2...v4.0.3
[4.0.2]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.1...v4.0.2
[4.0.1]: https://github.com/MetaMask/action-npm-publish/compare/v4.0.0...v4.0.1
[4.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v3.2.0...v4.0.0
[3.2.0]: https://github.com/MetaMask/action-npm-publish/compare/v3.1.1...v3.2.0
[3.1.1]: https://github.com/MetaMask/action-npm-publish/compare/v3.1.0...v3.1.1
[3.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v3.0.0...v3.1.0
[3.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v2.1.1...v3.0.0
[2.1.1]: https://github.com/MetaMask/action-npm-publish/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/MetaMask/action-npm-publish/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/MetaMask/action-npm-publish/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/MetaMask/action-npm-publish/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/MetaMask/action-npm-publish/releases/tag/v1.0.0
