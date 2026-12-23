# Autosana CI/CD Github Action

CI integration to upload new builds and trigger flows from GitHub workflows.

See the [Autosana GitHub Action guide](https://docs.autosana.ai/ci-cd-integration)
for setup instructions and complete workflow examples.

## Basic usage

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app/outputs/flutter-apk/app-release.apk
```

## iOS usage

```yaml
# Simulator build (zipped .app)
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: build/MyApp.app.zip

# Real-device build (.ipa) — required to run on physical devices
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: build/MyApp.ipa
```

Upload the artifact with its real extension — don't re-zip a `.ipa`. The
extension determines the target: a `.ipa` runs on **real devices**, while a
zipped `.app` bundle (`.zip`) runs on the **iOS simulator**.

For apps that need shared-device compatibility shims (Keychain access groups, App Groups, MSAL), set
`enable-ios-resigning-compatibility: true` once. The preference is saved on
the app and inherited by future `.ipa` uploads. Set it to `false` to disable
compatibility shims for the app.

## Web usage

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: web
    app-id: my-web-app
    url: https://preview.example.com
```

## Optional inputs

Shared optional inputs:

- `name`: Display name for the app
- `app-id`: Optional for mobile (required for web, see below). On mobile it is a custom identifier that keeps several apps with the same bundle ID in one environment, for example one per release version (`v7.12.0`). The app is created on first upload. A mobile `app-id` can be up to 64 characters: lowercase letters, numbers, dots, hyphens, and underscores. It must start and end with a letter or number, with no two separators in a row. A web `app-id` allows only lowercase letters, numbers, and hyphens.
- `environment`: Environment name such as `staging` or `production`. Chrome extensions are organization-wide and ignore this input.
- `location`: Web and Android runs. ISO country code, such as `MX`, that the runs this upload starts route their traffic through. See [Run location](#run-location).
- `locale`: Web, Android, and iOS runs. Language and region the runs this upload starts use, such as `de-DE`, `en-MX` or `de`. Physical devices also support it. See [Run language and region](#run-language-and-region).
- `api-url`: Override the API base URL. Defaults to `https://backend.autosana.ai`
- `variables`: Key-value variables exposed to flow instructions via `${env:KEY}`. Use `KEY1=VALUE1,KEY2=VALUE2`.
- `suite-ids`: Comma-separated suite UUIDs to run after a web or mobile upload
- `flow-ids`: Comma-separated flow UUIDs to run after a web or mobile upload
- `suite-keys`: Comma-separated code-managed suite keys to run from the checked-out commit
- `flow-keys`: Comma-separated code-managed flow keys to run from the checked-out commit
- `folder-ids`: Comma-separated dashboard folder UUIDs to run after a web or mobile upload. Copy an ID from the folder's **⋯** menu on the Flows page (**Copy folder ID**). Runs every suite and flow in those folders and the folders inside them. Combine with `suite-ids`/`flow-ids`/`labels` to add to the selection.
- `folder-paths`: Comma-separated code-managed folder paths relative to `.autosana/`, such as `Auth/Onboarding`, to run from the checked-out commit
- `labels`: Comma-separated label names to run after a web or mobile upload (e.g. `smoke` or `smoke,regression`). Runs the union of every suite and flow carrying any of the given labels, so you can replace long `flow-ids` lists with a single label. Combine with `suite-ids`/`flow-ids` to add to the selection. If no suite or flow matches, the action fails.
- `web-browser`: Web only. Playwright engine to run on — `chrome` (default, real Google Chrome with proprietary codecs and DRM), `chromium` (bundled Chromium engine, no codecs / DRM), `firefox`, `edge`, or `webkit` (Safari's engine). Aliases accepted: `msedge` → `edge`. Ignored for mobile. Leave it out with `device-image`: the image sets the browser.
- `dependencies`: Web runs only. A JSON array overriding the web app's default Chrome extension loadout for upload-triggered automations and direct runs. Omit it to inherit defaults, pass `'[]'` to load no extensions, or provide extension app UUIDs and optional build pins such as `'["app-uuid",{"app_id":"app-uuid","app_build_id":"build-uuid"}]'`. Requires a flow, suite, folder, or label selector. Currently unsupported with `suite-keys` and `folder-paths`.
- `max-concurrency`: A whole number from 1 to 1000. Of the tests the step starts, at most this many run concurrently, and the rest wait their turn, so a capped run takes longer. For this run it overrides each suite's saved limit, and it applies when any flow, suite, folder, or label selector triggers tests. Runs that an upload starts through an automation use the limit saved on that automation.
- `priority`: Whole number from 1 to 100 (default 50). Higher priority starts first when your workspace's tests wait. Needs a flow, suite, folder, or label selector. See [Run priority](https://docs.autosana.ai/suites#run-priority).
- `limit-to-unmetered-slots`: `true` or `false`. `true`: the tests this step starts use only your company's unmetered slots and pay no device time. They wait when no slot is free. Set `timeout-minutes` on the job to stop the step sooner. Canceling the job does not cancel the Autosana runs. `false`: the tests may pay for device time. Omitted: your company's setting applies. Applies when an ID, key, folder, or label selector triggers tests. Runs that an upload starts through an automation follow your company's setting.
- `check-name`: Name of a GitHub check that shows the result on the commit, so the job does not have to wait for it. Needs a flow, suite, folder, or label selector. See [Show the result as a GitHub check](#show-the-result-as-a-github-check).
- `wait`: Whether to wait for triggered flows to finish and gate the job on their result. Defaults to `true`. Set to `false` to trigger the flows, print their run links, and exit immediately without blocking CI (fire-and-forget). Applies when any flow, suite, folder, or label selector triggers tests. With either value, the step fails when Autosana does not start a requested test or suite. Snoozed tests do not count.
- `enable-ios-resigning-compatibility`: iOS `.ipa` only. Persist whether `.ipa` uploads apply iOS re-signing compatibility shims (Keychain, App Groups, MSAL) on shared physical devices. Omit it to inherit the app's saved preference. (`enable-ios-keychain-access-group-remapping` remains accepted as a deprecated alias.)
- `physical-device`: Mobile runs only. Set to `true` to run on real hardware. Defaults to `false`.
- `device-model`: Mobile runs only. Model from the Autosana device catalog, such as `Pixel 10 Pro`, or `latest`. Two-device flows use it for both devices.
- `os-version`: Mobile runs only. OS version supported by the selected model, such as `17`, or `latest`. Two-device flows use it for both devices.
- `model-match`: Real-device runs only. `similar` (default) lets a busy pinned `device-model` fall back to a similar free model; `exact` keeps that model.
- `os-version-match`: Real-device runs only. `similar` (default) lets a busy pinned `os-version` fall back to a nearby version; `exact` keeps that version. With nothing acceptable free, runs wait up to 5 minutes, then fail.
- `devices`: Mobile runs only. JSON array of exactly two ordered device selections, used instead of the device inputs above to choose each device of a two-device flow. Entries can mix physical and virtual devices (including pairing a private device with a simulator or emulator). One-device flows in the same run use the first entry and run the step's app. An entry can name one of your private devices with `private_device_id` or `private_device_name`. An entry can also run another app, named with `bundle_id`, `app_id`, and/or `platform` (`ios` or `android`), and pin a build with `app_build_id`. See [Run a different app on each device](#run-a-different-app-on-each-device).
- `private-device`: Mobile runs only. ID or name of one of your private devices (your own phones). Runs the triggered flows on that phone. Implies `physical-device: true`. See [Run on a private device](#run-on-a-private-device).
- `device-image`: Android and web runs. Name of a device image to run on: an Android emulator or a browser your workspace saved with apps or extensions installed and accounts signed in. Flows triggered by this step start on a fresh copy of it. See [Run on a device image](#run-on-a-device-image).

Direct test runs resolve code-managed flows, suites, and labels from the exact
checked-out commit. GitHub repository metadata and a full commit SHA are required
when any test selector is provided.

Use stable YAML keys instead of Autosana UUIDs for code-managed targets. Flow keys,
suite keys, and folder paths can be combined with each other, but not with ID or
label selectors. A folder path runs every suite and flow filed in that directory
of `.autosana/` and the directories inside it:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app-release.apk
    flow-keys: "auth/login,checkout"
    suite-keys: "smoke"
    folder-paths: "Auth/Onboarding"
```

Device inputs apply when any flow, suite, or label selector triggers a run. Use
`latest` to make rolling model and OS selection explicit in checked-in workflows:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app-release.apk
    suite-ids: "suite-uuid"
    physical-device: false
    device-model: latest
    os-version: latest
```

Set either input independently and use `latest` (or omit the other input) to
keep that dimension rolling. To pin both the model and OS:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app-release.apk
    suite-ids: "suite-uuid"
    physical-device: false
    device-model: Pixel 10 Pro
    os-version: "17"
```

Omitting `device-model` and `os-version` retains the same rolling-latest
behavior for backward compatibility.

Real devices are shared, so a pinned model can be busy. By default the run then
uses the closest free device (same model on another OS, then the nearest model).
Set `model-match` or `os-version-match` to `exact` to keep that field fixed.
For example, any free phone on iOS 26.0, preferring iPhone 16 Pro:

```yaml
    physical-device: true
    device-model: iPhone 16 Pro
    os-version: "26.0"
    os-version-match: exact
```

One run can mix one-device and two-device flows, for example under a shared
label. No extra input is needed: a flow configured to use two devices runs on
two devices matching the selection above.

To choose each device of a two-device flow, pass an ordered JSON array through
`devices` instead. Each entry supports `physical`, `model`, `os_version`, and `match` (for example `{"os_version": "exact"}`).
An entry can instead name a private device with `private_device_id` or
`private_device_name` (see [Run on a private device](#run-on-a-private-device)).
One-device flows in the same run use the first entry and run the step's app.
Do not combine `devices`
with `physical-device`, `device-model`, `os-version`, `model-match`, or `os-version-match`.

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: build/MyApp.ipa
    labels: "regression"
    devices: |
      [
        {"physical": true, "model": "iPhone 17 Pro", "os_version": "26"},
        {"physical": true, "model": "iPhone 16 Pro", "os_version": "18"}
      ]
```

Use `[{"physical": false}, {"physical": false}]` for two rolling Latest
virtual devices.

### Run a different app on each device

Each device of a two-device flow runs the step's app (`bundle-id`), unless the
device's `devices` entry names another app with `bundle_id`, `app_id`, and/or
`platform` (`"ios"` or `"android"`). `app_id` takes an app UUID or a custom app
ID. Set `platform` to `"ios"` or `"android"` when pairing across operating systems
by `bundle_id`, or when targeting the single app for the other mobile OS in the
same environment. The other app must use the same environment as the step's app,
and web apps cannot be mixed with mobile devices. Entries in a pair can also mix
physical or private devices with virtual simulators or emulators.

Without `app_build_id`, the device runs the other app's build from this commit
(see [Commit detection](#commit-detection-and-trusted-checkouts)), never an
older build. Upload that build before the step that runs tests, as in the
example below. When the apps build in separate jobs, run the tests in a job
that `needs:` both build jobs. A step with or without `build-path` waits up to
10 minutes for the other app's build. The wait cannot cover an app that nobody
has uploaded yet when the entry names that app with `app_id` alone. Name a new
app with `bundle_id` (and `platform` when cross-OS) instead.

To run a build from another commit or repository, set `app_build_id` to that
build's ID. Find the ID with
[List App Builds](https://docs.autosana.ai/api-apps#list-app-builds).

```yaml
- uses: autosana/autosana-ci@main # upload the Android rider app, run no tests
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.rider
    build-path: build/app-release.apk
- uses: autosana/autosana-ci@main # iOS driver (private phone) + Android rider (emulator)
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.driver
    build-path: build/Driver.ipa
    labels: "ride-share"
    devices: |
      [
        {"private_device_name": "QA iPhone"},
        {"physical": false, "bundle_id": "com.example.rider", "platform": "android"}
      ]
```

### Run on a private device

To run on one of your own phones, pass its ID or name through `private-device`.
It implies `physical-device: true`. The phone must run the same platform as the upload.

Use the ID in CI, because a device's name can be changed in the dashboard. To
find the ID, open the device in the Autosana dashboard and copy the part of the
page address right after `/devices/` (`/devices/<id>`).
`GET /api/v1/devices/private` also lists your private devices with their `id`
and name (`nickname`). Send your API key in the `X-API-Key` header.

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: build/MyApp.ipa
    labels: "smoke"
    private-device: 3f1c2a4e-9b7d-4c1a-8e2f-0a1b2c3d4e5f
```

A name also works, matched without regard to case, such as
`private-device: "QA iPhone 15"`. Put names in quotes: YAML reads ` #` as the
start of a comment, and `: ` breaks the file. A value shaped like an ID is
always read as an ID. A device's UDID (from the **Copy UDID** button) is neither
its ID nor its name. The action refuses a value shaped like an iOS UDID.

Do not combine it with `devices`, `device-model`, `os-version`, `model-match`,
`os-version-match`, or `location`. The input applies only when the step selects
tests.

`private-device` picks one phone for the whole run, so a two-device flow cannot
use it. Name a private device in a `devices` entry instead, with
`private_device_id` (best in CI) or `private_device_name` (matched without regard
to case, up to 100 characters). Set only one of them in an entry, and no
`model`, `os_version`, or `match`. Leave out `physical` or set it to `true`. The
other entry can be another private device, a shared real device
(`"physical": true`), or a simulator or emulator (including on the other mobile
OS), but not the same device:

```yaml
    devices: |
      [
        {"private_device_id": "3f1c2a4e-9b7d-4c1a-8e2f-0a1b2c3d4e5f"},
        {"physical": true, "model": "iPhone 16 Pro"}
      ]
```

A step with a private device in `devices` cannot set `location`.

### Run on a device image

A device image is an Android emulator or a browser your workspace saved with
apps or extensions installed and accounts signed in. To start the triggered
flows on a fresh copy of one, pass its name through `device-image`:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app-release.apk
    labels: "smoke"
    device-image: "Signed-in wallet"
```

For a web app, name a browser image:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: web
    app-id: my-web-app
    url: https://preview.example.com
    labels: "smoke"
    device-image: "Signed-in wallet"
```

An Android app runs on an Android image and a web app on a browser image. The
action refuses `device-image` on iOS and Chrome extension steps. A browser image
runs in the browser it was saved from, so do not set `web-browser` with it. The
extensions a browser image holds always load, and `dependencies` adds others
beside them. Do not combine `device-image` with `physical-device: true`,
`device-model`, `os-version`, `model-match`, `os-version-match`, `devices`, or
`private-device`.
The input applies only when the step selects tests.

### Fire-and-forget runs

By default, when you pass a flow, suite, or label selector, the action waits for the flows to finish so the job's exit code reflects the test result. To instead trigger the runs and let CI move on while tests execute on Autosana, set `wait: false`:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: ./build/MyApp.app.zip
    suite-ids: "uuid-1,uuid-2"
    wait: false
```

With either `wait` value, the step fails when Autosana does not start a requested test or suite. Snoozed tests do not count. The log lists each reason.

The workflow job no longer shows whether the tests passed. To see the result on the commit and the pull request, set `check-name`.

### Show the result as a GitHub check

With `check-name`, Autosana puts a check with that name on the commit. It is in progress when the step ends, links to the run, and turns green or red when the tests end. Use it with `wait: false`, so you do not pay for a runner that waits:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: ios
    bundle-id: com.example.app
    build-path: ./build/MyApp.app.zip
    labels: "smoke"
    wait: false
    check-name: "E2E iOS"
```

- The check passes by the same rule as a job that waits. A failed, stopped, or skipped test, or a test that did not start, turns it red. Snoozed tests do not count.
- Give each step on a commit its own name, for example one per device. A second step with the same name replaces the first one's result. Use a name that no workflow job has.
- If you re-run a test in Autosana, or re-run the job, the same check shows the new result.
- After 24 hours without a result, the check turns red.
- To block merges on the result, make the check required in your branch protection rules or ruleset.
- The Autosana GitHub App must have access to the repository. If GitHub refuses the check, the step fails and no tests start.

### Snoozed tests

Tests with the `snoozed` label are skipped, unless the run names only that one test (a single `flow-ids` or `flow-keys` entry and no other selector). The action lists each skipped one as `SNOOZED` and does not count it as a failure. A run whose tests are all snoozed passes with `0 ran, all N snoozed`. The step still fails when Autosana does not start another requested test or suite ([Fire-and-forget runs](#fire-and-forget-runs)).

### Run tests without uploading

For mobile, leave `build-path` empty to run the selected tests on the build
already uploaded for this commit. Use this when several jobs of one workflow
test the same build on different devices: one job uploads, the others only run
tests. Build in a separate job that the test jobs `needs:`, so the
other jobs wait only for the upload, not the build. A job without a build waits up to 10 minutes from the
start of the action for that upload, then fails with `No build for commit <sha>`. If the commit already has a build,
for example from an earlier run of the workflow, it uses that build at once. It
needs a flow, suite, folder, or label selector, and ignores the upload-only
inputs `name` and `enable-ios-resigning-compatibility`.

```yaml
jobs:
  build:
    runs-on: macos-latest
    steps:
      # ... build build/MyApp.app.zip ...
      - uses: actions/upload-artifact@v4
        with:
          name: ios-build
          path: build/MyApp.app.zip

  test:
    needs: build # start testing only once the build exists
    runs-on: ubuntu-latest
    strategy:
      matrix:
        device:
          - { model: "iPhone 17 Pro", upload: true }
          - { model: "iPad Pro 13-inch (M5)" }
    steps:
      - uses: actions/download-artifact@v4
        if: matrix.device.upload
        with:
          name: ios-build
          path: build
      - uses: autosana/autosana-ci@main
        with:
          api-key: ${{ secrets.AUTOSANA_KEY }}
          platform: ios
          bundle-id: com.example.app
          build-path: ${{ matrix.device.upload && 'build/MyApp.app.zip' || '' }}
          device-model: ${{ matrix.device.model }}
          labels: smoke
```

Platform-specific required inputs:

- Mobile (`android` or `ios`): `bundle-id`, and `build-path` unless the step selects tests to run on this commit's existing build
- Chrome extension (`chrome-extension`): `bundle-id`, `build-path` (a `.zip` containing the unpacked Manifest V3 extension)
- Web (`web`): `app-id`, `url`

Chrome extension Actions only upload extension builds. Do not pass flow, suite,
or label selectors to that step. Attach the extension to a web app, then
trigger tests in a separate `platform: web` Action step; use that app's default
extensions or the web step's `dependencies` override.

### Web extension loadout overrides

The `dependencies` input changes the Chrome extensions loaded for web runs
triggered by the upload's configured automations and by any flow, suite, or
label selector:

```yaml
# Omit dependencies to inherit the web app's configured defaults.
labels: smoke

# Run without any configured extensions.
dependencies: '[]'

# Load an extension's active build plus a pinned build of another extension.
dependencies: >-
  ["11111111-1111-1111-1111-111111111111",
   {"app_id":"22222222-2222-2222-2222-222222222222",
    "app_build_id":"33333333-3333-3333-3333-333333333333"}]
```

This input is not supported with `suite-keys`, `folder-paths`, mobile, or Chrome extension uploads.

### Run location

Set `location` to an ISO country code to send a run's traffic from that country:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: web
    app-id: my-web-app
    url: https://preview.example.com
    location: MX
    labels: smoke
```

It applies to every run the upload starts: the step's own flow, suite, or label
selection, the app's CI/CD automations (replacing an automation's own location),
and later PR test runs against that build. Without it, each automation uses its
own location.

It works for web runs and Android emulator runs. iOS uploads and physical
devices refuse a location, and Chrome extension uploads do not accept one. Your
organization must have Run Location enabled. The run's GPS position also moves
to that country, unless `locale` names a country.

### Run language and region

Set `locale` to a language and region tag to open the app in that language:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: web
    app-id: my-web-app
    url: https://preview.example.com
    locale: de-DE
    labels: smoke
```

Use `locale` to change the language the app shows. Use `location` only when servers must see traffic from another country.

Any supported language works with any country `location` accepts, such as
`en-MX` for English with Mexican dates and money. A bare language such as `de`
works too.

A country in `locale` also moves the GPS position to that country, and sets
its time zone on web and Android emulators. When `locale` and `location` name
different countries, GPS and time zone follow `locale` and only the IP address
follows `location`. A bare language changes neither.

Like `location`, it applies to every run the upload starts, including PR
runs, and replaces an automation's own language. It works for web, Android,
and iOS runs, on emulators, simulators and physical devices. Chrome extension
uploads do not accept one.

## Outputs

| Output | Description |
| --- | --- |
| `batch-id` | ID of the triggered test batch. Available even when tests fail. |
| `status` | `passed`, `failed`, `error`, or `triggered` (`wait: false`). Empty when no tests were triggered. |
| `passed-count` | Flows that passed. |
| `failed-count` | Flows that failed. |
| `skipped-count` | Flows that were skipped. |
| `total-count` | Flows the API counted, which excludes skipped flows. |
| `results-path` | Path to a JSON file under `RUNNER_TEMP` with the final status response from the API. |

The counts and `results-path` are empty unless `wait` is `true` and the run completed. The outputs are set even when the step fails, so use `if: always()` to read them. The results file can contain flow summaries, so treat it as sensitive and don't print it.

```yaml
- id: autosana
  uses: autosana/autosana-ci@main
  with: { api-key: "${{ secrets.AUTOSANA_KEY }}", platform: android, bundle-id: com.example.app, build-path: app.apk, labels: smoke }
- if: always()
  run: echo "${{ steps.autosana.outputs.status }}: ${{ steps.autosana.outputs.passed-count }}/${{ steps.autosana.outputs.total-count }} passed"
```

## Example with optional inputs

Instead of maintaining a long `flow-ids` list, label your suites and flows in
Autosana and run them all by label:

```yaml
- uses: autosana/autosana-ci@main
  with:
    api-key: ${{ secrets.AUTOSANA_KEY }}
    platform: android
    bundle-id: com.example.app
    build-path: build/app/outputs/flutter-apk/app-release.apk
    name: Example App
    environment: staging
    variables: "TEST_ACCOUNT=qa-smoke,CHECKOUT_VARIANT=control"
    labels: smoke
```

### Commit detection and trusted checkouts

The action detects the target commit automatically:

- PR events use the PR head SHA.
- `deployment` and `deployment_status` events use `deployment.sha`, falling back to `GITHUB_SHA` if the payload is unavailable. They do not use the workflow checkout's SHA.
- Other events retain checkout-based detection, falling back to `GITHUB_SHA` if Git is unavailable.

An explicit `commit-sha` always takes precedence. Use it for manual reruns targeting a different PR, or when you intentionally want to test a different commit from the deployment. Optional `branch-name` and `repo-full-name` inputs override the corresponding GitHub metadata. `commit-sha` must be a full 40-character SHA when selecting tests. The action pins web runs to the build returned by registration so concurrent previews cannot change the target.

The action gates its own workflow job. A scheduled workflow that tests another PR must publish a check on that PR's head SHA using `checks: write`; the scheduled job itself belongs to the scheduler's commit.
