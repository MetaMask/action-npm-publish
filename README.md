# action-npm-publish

This is a GitHub action that handles publishing to NPM for a project that represents a single package (in the case of a polyrepo) or a collection of packages (in the case of a monorepo). It runs in two jobs:

- With `dry-run: true`, the action packs the packages that were released in the commit into tarballs with `yarn pack`, uploads the tarballs as an artifact, and reports what would be published.
- With `dry-run: false`, the action downloads those tarballs and publishes them as they are, in a job that needs no checkout and no Yarn.

## Requirements

The job with the dry run needs the project checked out and built, **Yarn 4.16.0 or higher**, and the `node-modules` linker (`nodeLinker: node-modules`). The file `node_modules/.yarn-state.yml` must be present, which is generated when installing dependencies. The job that publishes needs neither a checkout nor Yarn.

This action depends upon the action `slackapi/slack-github-action@45a88b9581bfab2566dc881e2cd66d334e621e2c`. This action is authored by a Marketplace "verified creator". If your repository or organization restricts which actions can be used and does not allow Marketplace verified creators by default, ensure that this action is listed as an allowed action.

## Security

Yarn runs code from the repository: plugins, `yarnPath` releases, and lifecycle scripts. The dry run has no publishing credentials, and it first sanitises the checkout:

- Yarn is pointed to a minimal configuration file stored outside of the checkout, so `.yarnrc.yml` in the repository (including its plugins) is not loaded. The configuration sets `nodeLinker: node-modules` and disables scripts (`enableScripts: false`), telemetry, and environment file injection. Packages are always published to `https://registry.npmjs.org`, and custom registries are not supported.
- `~/.yarnrc.yml` is removed.
- `YARN_*` environment variables override the configuration file, so they are unset before Yarn runs. If you set a Yarn setting through an environment variable (e.g., `YARN_NPM_PUBLISH_REGISTRY`) in the job with the dry run, it has no effect.
- The lifecycle scripts that Yarn or npm may run when packing or publishing (e.g., `prepublish`, `prepack`, and `postpack`) are removed from the `package.json` of every package that may be released. These scripts do not run, so any build step must happen before the dry run.

Sanitising is not a boundary against code that already ran in the same job: a build step can change environment variables, `PATH`, and the files of this action. Run the dry run in a job that did not run the build, as in the [example](#publish-with-oidc) below. The build job only uploads `node_modules/.yarn-state.yml` and `packages/*/dist`, and the dry-run job downloads that artifact by its ID. The artifact can then only add files to those paths in the checkout, and not overwrite the manifests. If the build job uploads more, e.g., `packages`, restore only the paths that the packages need instead.

The job that publishes runs no code from the repository. It downloads the tarballs by the ID of the artifact that the dry run uploaded them to (the `artifact-id` output of the dry run), so they are the tarballs that were packed, and not ones that replaced them under the same name. It only publishes tarballs that only set `access` and `registry` in `publishConfig`, where `registry` is `https://registry.npmjs.org`.

It doesn't check anything else in the tarballs. The dry run only packs packages that aren't private and have a version, and it packs them with the manifests from Git, as long as it runs in a job that did not run the build.

## Usage

### Quick start

If you're in a hurry, take a look at the [`publish-release` workflow](https://github.com/MetaMask/metamask-module-template/blob/main/.github/workflows/publish-release.yml) from the [module template](https://github.com/MetaMask/metamask-module-template), which uses this action to publish appropriate packages whenever a release commit is merged, once in dry-run mode and once in "real" mode. (A release commit is a commit that changes the version of the primary package within the project, whether that is the sole package in the case of a polyrepo package, or the root package in the case of a monorepo.)

### Reusable workflow

The simplest way to use the action is the reusable workflow in this repository. It runs the build, the dry run, and the publish in separate jobs, as in the [example](#publish-with-oidc) below:

```yaml
jobs:
  publish-npm:
    uses: MetaMask/action-npm-publish/.github/workflows/publish.yml@v8
    permissions:
      contents: read
      id-token: write
      pull-requests: read
    with:
      build-command: yarn build
      build-patterns: packages/*/dist
    secrets:
      SLACK_WEBHOOK_URL: ${{ secrets.SLACK_WEBHOOK_URL }}
```

The workflow has these inputs:

- **`build-command`** _(optional)_. The command that builds the packages. If it is not set, nothing is built.
- **`build-patterns`** _(optional)_. Glob patterns for the files that the build command creates, one per line, relative to the root of the repository (e.g., `packages/*/dist` in a monorepo, or `dist` in a polyrepo). Only the files that match are passed from the build to the dry run. If it is not set, only `node_modules/.yarn-state.yml` is passed.
- **`npm-tag`** _(optional)_. The npm tag to publish to. Defaults to `latest`.

The workflow has one output, **`packages`**, which is the [`packages` output](#outputs) of the dry run.

The workflow has two optional secrets:

- **`BUILD_ENV`**. Secrets for the build command, as a JSON object of strings (e.g., `{"INFURA_KEY": "…"}`). Each entry becomes an environment variable of the build command, and nothing else gets them: not the install, the upload, or the later jobs.
  - Pass it from a single secret that holds the whole object (`BUILD_ENV: ${{ secrets.BUILD_ENV }}`), or write the object in your workflow and fill in the values from individual secrets and variables (e.g., `{"INFURA_KEY": "${{ secrets.INFURA_KEY }}", "LOG_LEVEL": "silent"}`), which can also contain plain values. In both cases, the result must be one valid JSON object, so a value with a `"` or a line break in it needs to be escaped.
  - Don't use `secrets: inherit`.
  - Names can be anything that is a valid environment variable name, except `GITHUB_*`, `RUNNER_*`, `ACTIONS_*`, and `INPUT_*`, which are reserved.
  - Values are masked in the log.
  - The build command, and everything it runs, can read the values, so only use this for secrets that you accept to expose to the code of the repository, and never for publishing credentials.
- **`SLACK_WEBHOOK_URL`**. The incoming webhook URL to announce the release to Slack.

The job that publishes uses the `npm-publish` environment, so the repository needs an environment with that name, which requires approval.

npm checks the workflow that calls the reusable workflow, so configure the trusted publisher of each package with the file name of your workflow (e.g., `main.yml`), not `publish.yml`, and with the `npm-publish` environment.

### Publish with OIDC

OIDC is the only supported authentication method. Grant the job that publishes the `id-token: write` permission, and configure each package on npm to trust the workflow. The packages are published with `--provenance` (for public repositories) and `--staged`, so they must be approved on npm before they are published.

The dry run and the publish are separate jobs. Pass the `artifact-id` output of the dry run to the job that publishes:

```yaml
jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      build-output-id: ${{ steps.upload.outputs.artifact-id }}
    steps:
      - uses: MetaMask/action-checkout-and-setup@v3
        with:
          is-high-risk-environment: true
          persist-credentials: false
      - run: yarn install --immutable
      - run: yarn build
      - id: upload
        uses: actions/upload-artifact@v7
        with:
          name: build-output
          include-hidden-files: true
          path: |
            node_modules/.yarn-state.yml
            packages/*/dist

  dry-run:
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: read
    outputs:
      artifact-id: ${{ steps.dry-run.outputs.artifact-id }}
    steps:
      - uses: MetaMask/action-checkout-and-setup@v3
        with:
          is-high-risk-environment: true
          persist-credentials: false
          skip-install: true
      - uses: actions/download-artifact@v8
        with:
          artifact-ids: ${{ needs.build.outputs.build-output-id }}
      - id: dry-run
        uses: MetaMask/action-npm-publish@v8
        with:
          dry-run: true

  publish:
    needs: dry-run
    runs-on: ubuntu-latest
    environment: npm-publish
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: MetaMask/action-npm-publish@v8
        with:
          dry-run: false
          artifact-id: ${{ needs.dry-run.outputs.artifact-id }}
```

### Initial publish

NPM requires a package to exist on the registry before OIDC can be configured for it. The action doesn't support tokens, so it can't do the very first publish: it fails if a package hasn't been published before and `dry-run` is `false`. Publish the package once yourself, configure OIDC for it, and use the action from then on.

### Dry run mode

The `dry-run` input is required, and must be `true` or `false`. The action doesn't decide it for you, so a missing OIDC permission fails the publish instead of silently turning it into a dry run.

In dry run mode, nothing is published. The action packs the packages, uploads the tarballs as an artifact (named by `artifact-name`, `npm-tarballs` by default), and reports what would be published, so you can look for files that shouldn't be published before approving the release:

- The job summary starts with a warning if a package has never been published, because the action can't publish it (see [Initial publish](#initial-publish)). It then has the release details: a link to the pull request, if there is one, and the packages that are released.
- The job summary shows the checksum and the integrity of each tarball. The log and the job summary list the files in each tarball, and the files that were added, modified, or deleted since the latest published version of the package, compared with `npm diff`.
- The job summary has the changelog entry of each package, if the package has a `CHANGELOG.md` with a `## [<version>]` (or `## <version>`) section for the released version.
- The full diffs are uploaded as an artifact (named `<artifact-name>-report`), as a `.diff` file for each package.

OIDC is not necessary, and packages that haven't been published before are allowed. Without a dry run, the action downloads the artifact with the ID in `artifact-id`, and fails if there is no such artifact.

### Slack announcements

You can optionally send deployment announcements to Slack by providing a `slack-webhook-url` input:

The absolute minimum configuration for this is:

```yaml
- uses: MetaMask/action-npm-publish@v8
  with:
    dry-run: true
    slack-webhook-url: ${{ secrets.SLACK_WEBHOOK_URL }}
```

The message can be customised with the `slack-icon-url`, `slack-username`, `slack-subteam`, and `slack-channel` inputs. By default, it mentions the `@metamask-npm-publishers` group. For example:

```yaml
- uses: MetaMask/action-npm-publish@v8
  with:
    dry-run: true
    slack-webhook-url: ${{ secrets.SLACK_WEBHOOK_URL }}
    slack-icon-url: https://ricky.codes/me.jpg
    slack-username: rickybot
    # The ID of a Slack user group, see: https://api.slack.com/reference/surfaces/formatting#mentioning-groups
    slack-subteam: S042S7RE4AE
    slack-channel: dev-channel
```

You can read more about these options in the [API](#api) section below.

![Example Slack announcement](./docs/assets/slack-announcement.png)

## API

### Inputs

- **`dry-run`** _(required)_. Whether to do a dry run, which packs the packages that were released in the commit, uploads the tarballs as an artifact, and reports what would be published, without publishing. Without a dry run, the action publishes the tarballs from that artifact. Must be `true` or `false`.

- **`artifact-id`** _(required if `dry-run` is `false`)_. The `artifact-id` output of the dry run. The action only publishes the tarballs in that artifact.

- **`base`** _(optional)_. The commit to compare the current commit to, to select the packages to release: the packages whose `version` differs. Only used for a dry run. Defaults to the commit before the push (`github.event.before`), or the parent of the current commit if that isn't available, e.g., for the first push of a branch. The action fetches the commit if it isn't available, using the token of the workflow (which needs the `contents: read` permission). Set it if you run the dry run for an event where `github.event.before` isn't the commit that you want to compare to.

- **`artifact-name`** _(optional)_. The name of the artifact that the dry run uploads the tarballs to. Defaults to `npm-tarballs`.

- **`npm-tag`** _(optional)_. The npm tag to publish to. Defaults to `latest`.

- **`slack-webhook-url`** _(optional)_. The incoming webhook URL associated with your Slack application for announcing releases to a Slack channel. This can be added under the "Incoming Webhooks" section of your Slack app configuration.

#### The following inputs only apply if `slack-webhook-url` is set...

- **`slack-icon-url`** _(optional)_. Url to the avatar used for the bot in Slack. If not set this defaults to the avatar in this repository.
- **`slack-username`** _(optional)_. The name of the bot as it appears on Slack. If not set this defaults to `MetaMask bot`.
- **`slack-subteam`** _(optional)_. The ID of the Slack user group to mention in the message. If not set this defaults to the `@metamask-npm-publishers` group (`S042S7RE4AE`). Set it to an empty string to not mention anyone.
- **`slack-channel`** _(optional)_. Use this if you want to post to a channel other than the default: `metamask-dev`.

### Outputs

- **`artifact-id`**. The ID of the artifact that the dry run uploaded the tarballs to. Pass it to the action that publishes, as the `artifact-id` input. Only set with `dry-run: true`.

- **`packages`**. The packages that the dry run packed, as JSON, in the shape that `MetaMask/action-publish-release` uses: an object with a `packages` property, which has an entry for each package, keyed by name, with its `name`, `path` (relative to the root of the repository), and `version`. Only set with `dry-run: true`.

  ```json
  {
    "packages": {
      "@metamask/snaps-cli": {
        "name": "@metamask/snaps-cli",
        "path": "packages/cli",
        "version": "0.19.2"
      }
    }
  }
  ```
