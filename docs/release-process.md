# Release process

How a release commit becomes a published npm package, for repositories that
use the reusable workflow
([`.github/workflows/publish.yml`](../.github/workflows/publish.yml)).
This is the recommended way to use the action. The diagrams go from the jobs, to
the steps of the action, to the scripts that the steps run.

In the diagrams, rounded boxes are steps, diamonds are conditions, cylinders
are artifacts, and red nodes are failures.

## 1. Workflow: jobs and artifacts

```mermaid
flowchart TD
    trigger(["Caller workflow calls publish.yml<br/>inputs: build-command, build-patterns, npm-tag"])

    subgraph bj ["Job: build (contents: read)"]
        b1("MetaMask/action-checkout-and-setup<br/>is-high-risk-environment, persist-credentials: false<br/>installs dependencies")
        b2("Build: bash -e -o pipefail -c build-command<br/>skipped if build-command is empty<br/>BUILD_ENV secret exported for this step only")
        b3("actions/upload-artifact<br/>if-no-files-found: error")
        b1 --> b2 --> b3
    end

    art_build[("build-output<br/>node_modules/.yarn-state.yml<br/>+ files in build-patterns")]

    subgraph dj ["Job: dry-run (contents + pull-requests: read)"]
        d1("action-checkout-and-setup<br/>skip-install: true")
        d2("actions/download-artifact<br/>artifact-ids: build artifact-id")
        d3("Restore build output<br/>cp -R --parents for each pattern")
        d4("uses: $/<br/>dry-run: true, slack-webhook-url<br/>see diagram 2")
        d1 --> d2 --> d3 --> d4
    end

    art_tar[("npm-tarballs<br/>*.tgz, retention 4 days")]
    art_report[("npm-tarballs-report<br/>*.tgz + *.diff")]

    subgraph pj ["Job: publish (environment: npm-publish, id-token: write)"]
        p0{"Environment<br/>approval"}
        p1("uses: $/<br/>dry-run: false, npm-tag<br/>artifact-id: dry-run output<br/>see diagram 2")
        p0 -- approved --> p1
    end

    npm[("npm registry<br/>staged publish")]
    fail_build(["Job fails"])
    fail_approval(["Not published"])

    trigger --> b1
    b3 --> art_build
    art_build --> d2
    d4 --> art_tar
    d4 --> art_report
    d4 -- "output: artifact-id" --> p0
    art_tar -- "download by artifact-id" --> p1
    p1 --> npm
    b2 -. "non-zero exit" .-> fail_build
    p0 -. "rejected or timed out" .-> fail_approval

    classDef failure fill:#fde2e2,stroke:#c0392b,color:#000
    class fail_build,fail_approval failure
```

## 2. Action: steps in `action.yml`

The same steps run in both jobs. `dry-run` decides which of them run.

```mermaid
flowchart TD
    a1("Check the inputs")
    a1c{"dry-run is true or false?<br/>npm-tag matches the tag pattern?<br/>artifact-id is numeric, if publishing?"}
    fail_inputs(["Fail: invalid input"])

    a1 --> a1c
    a1c -- no --> fail_inputs
    a1c -- yes --> mode{"dry-run?"}

    subgraph dry ["dry-run: true"]
        s1("scripts/sanitize.sh")
        s2("scripts/pack.sh<br/>SELECT_BASE: base or github.event.before")
        s3("actions/upload-artifact<br/>name: artifact-name, if-no-files-found: error<br/>output: artifact-id")
        s1 --> s2 --> s3
    end

    subgraph pub ["dry-run: false"]
        s4("actions/download-artifact<br/>artifact-ids: artifact-id<br/>to TARBALLS_DIRECTORY")
    end

    mode -- true --> s1
    mode -- false --> s4

    m1("scripts/main.sh<br/>looks up the pull request, then runs scripts/publish.sh<br/>see diagram 3")
    s3 --> m1
    s4 --> m1

    m2{"dry-run?"}
    m1 --> m2
    m2 -- true --> r1("actions/upload-artifact<br/>name: artifact-name-report<br/>tarballs + diffs")
    m2 -- false --> sl0
    r1 --> sl0

    sl0{"slack-webhook-url set?"}
    sl1("Generate Slack message<br/>gh api: version and pull request<br/>jq: payload, lists new-packages output")
    sl2("slackapi/slack-github-action<br/>continue-on-error: true")
    done_action(["Done"])
    sl0 -- yes --> sl1 --> sl2 --> done_action
    sl0 -- no --> done_action

    classDef failure fill:#fde2e2,stroke:#c0392b,color:#000
    class fail_inputs failure
```

## 3. Scripts: what each one checks

### Dry run: `sanitize.sh`, `pack.sh`, `select.sh`

```mermaid
flowchart TD
    z1("sanitize.sh: unset YARN_* variables<br/>write a minimal Yarn config outside the checkout<br/>set YARN_RC_FILENAME, remove ~/.yarnrc.yml")
    z2("For each public workspace:<br/>check publishConfig.registry<br/>delete lifecycle scripts from package.json")
    z2c{"registry is empty or<br/>registry.npmjs.org?"}
    fail_registry(["Fail: unsupported registry"])

    z1 --> z2 --> z2c
    z2c -- no --> fail_registry

    k1{"Yarn is at least 4.16?"}
    fail_yarn(["Fail: Yarn too old"])

    z2c -- yes --> k1
    k1 -- no --> fail_yarn

    sel1("select.sh: base = SELECT_BASE<br/>empty or all zeros: HEAD^")
    sel2{"Base commit available?"}
    sel3("git fetch the base, depth 1<br/>or depth 2 for HEAD^")
    sel4{"Fetch worked?"}
    fail_base(["Fail: base commit not available"])

    k1 -- yes --> sel1 --> sel2
    sel2 -- no --> sel3 --> sel4
    sel4 -- no --> fail_base

    sel5("yarn workspaces list --no-private<br/>compare version in HEAD with the base")
    sel6{"Selected: version differs,<br/>and is not 0.0.0?"}
    skip_pkg("Skip the package")

    sel2 -- yes --> sel5
    sel4 -- yes --> sel5
    sel5 --> sel6
    sel6 -- no --> skip_pkg

    any{"Any package<br/>selected?"}
    fail_none(["Fail: no packages to release"])
    dir{"TARBALLS_DIRECTORY<br/>empty or missing?"}
    fail_dir(["Fail: output directory not empty"])
    pack("For each package:<br/>yarn pack --out %s-%v.tgz<br/>workflow commands are off while it runs")
    fail_pack(["Fail: pack failed"])
    out(["Tarballs in TARBALLS_DIRECTORY"])

    sel6 -- yes --> any
    skip_pkg --> any
    any -- no --> fail_none
    any -- yes --> dir
    dir -- no --> fail_dir
    dir -- yes --> pack
    pack -. "non-zero exit" .-> fail_pack
    pack --> out

    classDef failure fill:#fde2e2,stroke:#c0392b,color:#000
    class fail_registry,fail_yarn,fail_base,fail_none,fail_dir,fail_pack failure
```

### Both modes: `publish.sh`

```mermaid
flowchart TD
    t0{"Any *.tgz in<br/>TARBALLS_DIRECTORY?"}
    fail_empty(["Fail: no tarballs"])
    t1("For each tarball: read package/package.json with tar and jq")
    t2{"name and version match the patterns?<br/>publishConfig only has access and registry?<br/>registry is registry.npmjs.org?"}
    fail_invalid(["Fail: tarball can't be published"])

    t0 -- no --> fail_empty
    t0 -- yes --> t1 --> t2
    t2 -- "no, for any tarball" --> fail_invalid

    n1("needs-publish.sh: npm view name@version")
    n2{"Version already<br/>on npm, or 0.0.0?"}
    n3("Skip, and log a notice")
    n4("Add to the pending list")
    n5{"npm view name<br/>finds nothing?"}
    n6("Add to new-packages")
    n7("Write new-packages to GITHUB_OUTPUT")

    t2 -- yes --> n1 --> n2
    n2 -- yes --> n3
    n2 -- no --> n4 --> n5
    n5 -- yes --> n6 --> n7
    n5 -- no --> n7
    n3 --> n7

    mode{"DRY_RUN?"}
    n7 --> mode

    subgraph dry ["DRY_RUN: true"]
        r1("report_release: log and job summary<br/>warning for new packages")
        r2("report_package for each:<br/>checksum, integrity, file list,<br/>changelog entry")
        r3("report_changes: npm diff against<br/>the latest published version<br/>writes name-version.diff")
        r3w("Warning only if the diff fails")
        r1 --> r2 --> r3
        r3 -. "npm diff fails" .-> r3w
    end

    subgraph live ["DRY_RUN: false"]
        l1{"Any new packages?"}
        fail_new(["Fail: nothing published<br/>publish manually, configure OIDC, re-run"])
        l2{"ACTIONS_ID_TOKEN_REQUEST_URL set?"}
        fail_oidc(["Fail: OIDC not available"])
        l3("npm stage publish tarball<br/>--tag npm-tag --ignore-scripts --registry<br/>--provenance if the repository is public<br/>NODE_AUTH_TOKEN unset, empty user config")
        fail_npm(["Fail: npm publish failed"])
        l1 -- yes --> fail_new
        l1 -- no --> l2
        l2 -- no --> fail_oidc
        l2 -- yes --> l3
        l3 -. "non-zero exit" .-> fail_npm
    end

    mode -- true --> r1
    mode -- false --> l1
    done_dry(["Dry run complete"])
    done_live(["Staged on npm, awaiting npm approval"])
    r3 --> done_dry
    r3w --> done_dry
    l3 --> done_live

    classDef failure fill:#fde2e2,stroke:#c0392b,color:#000
    class fail_empty,fail_invalid,fail_new,fail_oidc,fail_npm failure
```

## Notes

- Only the `build` job runs code from the repository. The `dry-run` and
  `publish` jobs don't install dependencies. The dry run also removes
  lifecycle scripts and ignores the repository's Yarn configuration, and the
  publish job has no checkout.
- The dry run packs the tarballs, and the publish job publishes the tarballs
  of that dry run, found by the artifact ID. They are validated again before
  they are published.
- A package that has never been published can't be released by the action,
  because OIDC can only be configured for a package that exists on npm. The
  dry run only warns, and the publish job refuses to publish anything, so a
  release is never published halfway.
- A re-run after a partial failure is safe, because versions that are already
  on npm are skipped.
