#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
}

# --- Upload environment payloads ---

@test "chrome-extension upload omits ignored environment from start and confirm payloads" {
    export PLATFORM="chrome-extension"
    export BUNDLE_ID="my-extension"
    export BUILD_PATH="$BATS_TEST_TMPDIR/extension.zip"
    export ENVIRONMENT="does-not-exist"
    touch "$BUILD_PATH"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "Starting upload process"
    assert_output --partial "Confirming upload"
    refute_output --regexp '"environment"[[:space:]]*:'
}

@test "mobile upload preserves environment in payloads" {
    export ENVIRONMENT="staging"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial '"environment": "staging"'
}

@test "mobile upload sends app-id in start, confirm, and run payloads" {
    export APP_ID="v7.12.0"
    export FLOW_IDS="uuid-1"

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -c '"app_id": "v7.12.0"' <<< "$output")" -eq 3 ]
}

@test "mobile upload omits app_id when app-id is not set" {
    export FLOW_IDS="uuid-1"

    run bash "$ENTRYPOINT"

    assert_success
    # Request payloads are pretty-printed; the compact mock responses carry their own app_id.
    refute_output --partial '"app_id": '
}

@test "chrome-extension upload omits app-id from start and confirm payloads" {
    export PLATFORM="chrome-extension"
    export BUNDLE_ID="my-extension"
    export BUILD_PATH="$BATS_TEST_TMPDIR/extension.zip"
    export APP_ID="v7.12.0"
    touch "$BUILD_PATH"

    run bash "$ENTRYPOINT"

    assert_success
    refute_output --partial '"app_id": '
}

@test "web upload preserves environment in payload" {
    export PLATFORM="web"
    export APP_ID="my-web-app"
    export URL="https://example.com"
    export ENVIRONMENT="staging"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial '"environment": "staging"'
}

# --- No flow IDs means skip ---

@test "no SUITE_IDS or FLOW_IDS exits 0 without running flows" {
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial "Running Flows"
}

# --- Flow triggering ---

@test "batch output survives failing tests" {
    export FLOW_IDS="uuid-1"
    export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/outputs"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure
    run cat "$GITHUB_OUTPUT"
    assert_output "batch-id=batch-001"
}

@test "failed dispatch does not publish a batch output" {
    export FLOW_IDS="uuid-1"
    export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/outputs"
    export MOCK_CURL_STATUS_RUN_FLOWS=422
    run bash "$ENTRYPOINT"
    assert_failure
    [ ! -e "$GITHUB_OUTPUT" ]
}

@test "FLOW_IDS triggers flow execution" {
    export FLOW_IDS="uuid-1,uuid-2"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Running Flows"
    assert_output --partial "Triggered"
}

@test "SUITE_IDS triggers flow execution" {
    export SUITE_IDS="suite-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Running Flows"
}

@test "flow and suite keys trigger the exact commit-scoped targets" {
    export FLOW_KEYS=$'\tauth/login, checkout\r'
    export SUITE_KEYS=$'smoke,\tpayments/regression '
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/key-selector-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '
      .flow_keys == ["auth/login", "checkout"]
      and .suite_keys == ["smoke", "payments/regression"]
      and .repo_full_name == "myorg/myrepo"
      and .ref == "0123456789abcdef0123456789abcdef01234567"
      and (has("flow_ids") | not)
      and (has("suite_ids") | not)
      and (has("labels") | not)
    ' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "folder ids run the dashboard folders at the built commit" {
    export FOLDER_IDS=" folder-1, folder-2 "
    export LABELS="smoke"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/folder-id-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "Running Flows"
    run jq -e '
      .folder_ids == ["folder-1", "folder-2"]
      and .labels == ["smoke"]
      and .ref == "0123456789abcdef0123456789abcdef01234567"
      and (has("folder_paths") | not)
      and (has("flow_keys") | not)
    ' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "folder paths run the repo folders at the built commit" {
    export FOLDER_PATHS=$'\tAuth/Onboarding, Smoke Tests \r'
    export SUITE_KEYS="smoke"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/folder-path-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '
      .folder_paths == ["Auth/Onboarding", "Smoke Tests"]
      and .suite_keys == ["smoke"]
      and .ref == "0123456789abcdef0123456789abcdef01234567"
      and (has("folder_ids") | not)
      and (has("flow_ids") | not)
    ' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "runs without folder selectors send no folder fields" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/no-folder-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '(has("folder_ids") | not) and (has("folder_paths") | not)' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "android device inputs produce the canonical nested device payload" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="false"
    export DEVICE_MODEL="Pixel 10 Pro"
    export OS_VERSION="17"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/android-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: false, model: "Pixel 10 Pro", os_version: "17"}' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "model-match and os-version-match are sent with the pinned real device" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="true"
    export DEVICE_MODEL="iPhone 16 Pro"
    export OS_VERSION="26.0"
    export OS_VERSION_MATCH="Exact"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/exact-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: true, model: "iPhone 16 Pro", os_version: "26.0", match: {os_version: "exact"}}' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "model-match rejects unknown values" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="true"
    export DEVICE_MODEL="iPhone 16 Pro"
    export MODEL_MATCH="closest"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "Unsupported 'model-match' value"
    refute_output --partial "Triggering flows"
}

@test "model-match requires a real device" {
    export FLOW_IDS="uuid-1"
    export DEVICE_MODEL="Pixel 10 Pro"
    export MODEL_MATCH="exact"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "only apply to real devices"
    refute_output --partial "Triggering flows"
}

@test "os-version-match needs a pinned os-version" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="true"
    export DEVICE_MODEL="iPhone 16 Pro"
    export OS_VERSION="latest"
    export OS_VERSION_MATCH="exact"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "os-version-match needs a pinned os-version"
    refute_output --partial "Triggering flows"
}

@test "os-version-match cannot be combined with devices" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": true}, {"physical": true}]'
    export OS_VERSION_MATCH="exact"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "cannot be combined with devices"
    refute_output --partial "Triggering flows"
}

@test "devices JSON keeps match on each real device" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": true, "model": "iPhone 16 Pro", "match": {"model": "exact"}}, {"physical": true}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/devices-match-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.devices[0].match == {model: "exact"} and (.devices[1] | has("match") | not)' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON produces the ordered two-device payload" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[
      {"physical": true, "model": "iPhone 17 Pro", "os_version": "26.0"},
      {"physical": true, "model": "iPhone 16 Pro", "os_version": "18.5"}
    ]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/two-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '
      (has("device") | not)
      and .devices == [
        {physical: true, model: "iPhone 17 Pro", os_version: "26.0"},
        {physical: true, model: "iPhone 16 Pro", os_version: "18.5"}
      ]
    ' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON preserves rolling selections" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/two-latest-devices-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '(has("device") | not) and .devices == [{physical: false}, {physical: false}]' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON rejects arrays that do not contain exactly two objects" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "devices must be a JSON array containing exactly two objects"
    refute_output --partial "Triggering flows"
}

@test "malformed devices JSON fails before triggering flows" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{bad json]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "devices must be valid JSON"
    refute_output --partial "Triggering flows"
}

@test "devices JSON rejects unknown fields and invalid value types" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": "yes", "modell": "iPhone"}, {"physical": false}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "each device may only contain physical, model, os_version, match, private_device_id, private_device_name, bundle_id, app_id, app_build_id, and platform, with valid values."
    refute_output --partial "Triggering flows"
}

@test "devices JSON without app fields sends today's request body" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"private_device_id": " 3F1C2A4E-9B7D-4C1A-8E2F-0A1B2C3D4E5F "}, {"physical": true, "model": "Pixel 10 Pro", "os_version": "16", "match": {"model": "exact"}}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/devices-without-apps"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '. == {
      bundle_id: "com.example.app",
      platform: "android",
      repo_full_name: "myorg/myrepo",
      ref: "0123456789abcdef0123456789abcdef01234567",
      flow_ids: ["uuid-1"],
      suite_ids: [],
      labels: [],
      devices: [
        {private_device_id: "3f1c2a4e-9b7d-4c1a-8e2f-0a1b2c3d4e5f"},
        {physical: true, model: "Pixel 10 Pro", os_version: "16", match: {model: "exact"}}
      ]
    }' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON sends each device's app fields" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": " com.example.rider ", "app_build_id": " 0A1B2C3D-0000-4000-8000-000000000001\t"}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/device-apps"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '
      .devices[1] == {physical: false, bundle_id: "com.example.rider", app_build_id: "0a1b2c3d-0000-4000-8000-000000000001"}
      and .devices[0] == {physical: false}
    ' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON passes an app on Device 1 only through unchanged" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false, "bundle_id": "com.example.rider"}, {"physical": false}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/device-1-app"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.devices == [{physical: false, bundle_id: "com.example.rider"}, {physical: false}]' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON accepts a custom app_id on an entry" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "app_id": " v7.12.0 "}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/device-custom-app-id"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.devices[1] == {physical: false, app_id: "v7.12.0"}' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON rejects an app_build_id that is not a build ID" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider", "app_build_id": "build-42"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "app_build_id must be a build ID."
    assert_output --partial "Find the build ID with the List App Builds API: GET /api/v1/apps/<app UUID>/builds."
    refute_output --partial "Triggering flows"
}

@test "devices JSON rejects an app_build_id that is blank after trimming" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "app_build_id": " \t "}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "app_build_id must be a build ID."
    refute_output --partial "Triggering flows"
}

@test "devices JSON refuses a non-string or null app field with the field list" {
    export FLOW_IDS="uuid-1"
    for field in bundle_id app_id app_build_id platform; do
        for value in 7 null; do
            export DEVICES="[{\"physical\": false}, {\"physical\": false, \"$field\": $value}]"

            run bash "$ENTRYPOINT"

            assert_failure
            assert_output --partial "each device may only contain physical, model, os_version, match, private_device_id, private_device_name, bundle_id, app_id, app_build_id, and platform, with valid values."
            refute_output --partial "jq:"
            refute_output --partial "Triggering flows"
        done
    done
}

@test "devices JSON rejects a blank bundle_id" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "  "}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "a device's bundle_id and app_id must not be blank."
    refute_output --partial "Triggering flows"
}

@test "devices JSON rejects a blank app_id" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false, "app_id": ""}, {"physical": false}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "a device's bundle_id and app_id must not be blank."
    refute_output --partial "Triggering flows"
}

@test "devices JSON rejects a non-string app_id" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "app_id": 7}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "bundle_id, app_id, app_build_id, and platform"
    refute_output --partial "Triggering flows"
}

@test "devices JSON trims and lowercases platform and allows mixed real and virtual pairs" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": true, "model": "Pixel 9"}, {"physical": false, "bundle_id": "com.example.rider", "platform": " IOS "}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/device-platform-mixed"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.devices == [{physical: true, model: "Pixel 9"}, {physical: false, bundle_id: "com.example.rider", platform: "ios"}]' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "devices JSON rejects unsupported or blank device platforms" {
    export FLOW_IDS="uuid-1"
    for invalid in "web" "windows" "  "; do
        export DEVICES="[{\"physical\": false}, {\"physical\": false, \"platform\": \"$invalid\"}]"

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial 'platform must be "ios" or "android"'
        refute_output --partial "Triggering flows"
    done
}

@test "devices JSON rejects a blank model" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false, "model": "   "}, {"physical": false}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "model and os_version must be non-empty when provided"
    refute_output --partial "Triggering flows"
}

@test "devices JSON rejects a blank OS version" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false, "os_version": "\t"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "model and os_version must be non-empty when provided"
    refute_output --partial "Triggering flows"
}

@test "devices JSON cannot be combined with legacy single-device inputs" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false}]'
    export DEVICE_MODEL="Pixel 10 Pro"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "devices cannot be combined with physical-device, device-model, or os-version"
    refute_output --partial "Triggering flows"
}

@test "whitespace-only single-device inputs do not conflict with devices JSON" {
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false}]'
    export DEVICE_MODEL="   "
    export OS_VERSION=$'\n\t'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/two-device-whitespace-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.devices == [{physical: false}, {physical: false}] and (has("device") | not)' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "physical-device true can select real hardware without a model" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="true"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/physical-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: true}' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "default mobile run omits device so the backend chooses the default" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/default-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e 'has("device") | not' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "explicit latest model and OS map to the default device payload" {
    export FLOW_IDS="uuid-1"
    export DEVICE_MODEL="latest"
    export OS_VERSION="latest"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/latest-device-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "device-model=latest uses rolling model selection"
    assert_output --partial "os-version=latest uses rolling OS selection"
    run jq -e 'has("device") | not' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "latest OS keeps a pinned device model" {
    export FLOW_IDS="uuid-1"
    export DEVICE_MODEL="Pixel 10 Pro"
    export OS_VERSION="latest"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/latest-os-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: false, model: "Pixel 10 Pro"}' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "latest model keeps a pinned OS version" {
    export FLOW_IDS="uuid-1"
    export DEVICE_MODEL="latest"
    export OS_VERSION="17"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/latest-model-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: false, os_version: "17"}' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "physical latest emits only the physical target" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="true"
    export DEVICE_MODEL="latest"
    export OS_VERSION="latest"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/physical-latest-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.device == {physical: true}' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "invalid physical-device value fails before triggering flows" {
    export FLOW_IDS="uuid-1"
    export PHYSICAL_DEVICE="yes"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "Unsupported 'physical-device' value"
    refute_output --partial "Triggering flows"
}

# --- Labels ---

@test "LABELS alone triggers flow execution" {
    export LABELS="smoke"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Running Flows"
    assert_output --partial "Triggered"
}

@test "LABELS are sent to run-flows as a JSON array of names" {
    export LABELS="smoke, regression"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"labels"'
    assert_output --partial '"smoke"'
    assert_output --partial '"regression"'
    assert_output --partial '"repo_full_name": "myorg/myrepo"'
    assert_output --partial '"ref": "0123456789abcdef0123456789abcdef01234567"'
}

@test "LABELS combine with FLOW_IDS (union) in the payload" {
    export LABELS="smoke"
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"smoke"'
    assert_output --partial '"uuid-1"'
}

@test "empty labels omit the run step (no LABELS/SUITE_IDS/FLOW_IDS exits 0)" {
    export LABELS=""
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial "Running Flows"
}

# The backend resolves an unknown label to an empty match and returns a 4xx;
# the action must surface that as a failure rather than exit green.
@test "unknown label (backend 4xx / empty match) fails the action" {
    export LABELS="does-not-exist"
    export MOCK_CURL_STATUS_RUN_FLOWS=422
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Failed to trigger flows"
}

@test "web platform forwards labels in the run payload" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export LABELS="smoke"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"labels"'
    assert_output --partial '"smoke"'
    assert_output --partial '"repo_full_name": "myorg/myrepo"'
    assert_output --partial '"ref": "0123456789abcdef0123456789abcdef01234567"'
}

@test "direct selectors require a full checked-out commit SHA" {
    export LABELS="smoke"
    export MOCK_GIT_SHA="short-sha"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "full Git commit SHA"
    refute_output --partial "Triggering flows"
}

@test "key selectors require a full checked-out commit SHA" {
    export FLOW_KEYS="auth/login"
    export MOCK_GIT_SHA="short-sha"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "full Git commit SHA"
    refute_output --partial "Triggering flows"
}

@test "direct selectors reject a multiline commit SHA" {
    export LABELS="smoke"
    export MOCK_GIT_SHA=$'0123456789abcdef0123456789abcdef01234567\nextra'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "full Git commit SHA"
    refute_output --partial "Triggering flows"
}

@test "direct selectors require GitHub repository metadata" {
    export LABELS="smoke"
    export GITHUB_REPOSITORY=""

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "require GITHUB_REPOSITORY"
    refute_output --partial "Triggering flows"
}

@test "device inputs on web warn before being ignored" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export DEVICE_MODEL="Pixel 10 Pro"
    export OS_VERSION="17"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "device selection inputs are mobile-only"
    assert_output --partial "ignoring them for platform 'web'"
}

@test "devices input on web is ignored" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export DEVICES='[{"physical": false}, {"physical": false}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/web-devices-request"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "device selection inputs are mobile-only"
    run jq -e '(has("device") | not) and (has("devices") | not)' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "malformed devices input on web is ignored" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export DEVICES='[{bad json]'
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "device selection inputs are mobile-only"
}

# --- No-wait (fire-and-forget) mode ---

@test "wait=false triggers flows then exits 0 without polling for results" {
    export FLOW_IDS="uuid-1"
    export WAIT="false"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Triggered"
    assert_output --partial "Not waiting for results (wait: false)"
    # It must NOT enter the polling loop or print a results summary.
    refute_output --partial "Waiting for results..."
    refute_output --partial "Results Summary"
}

@test "wait=false ignores failing flow status and still exits 0" {
    # Fire-and-forget means CI is not gated on results. The initial status GET
    # (best-effort, for printing links) returns a fixture where a flow has
    # already failed — proven by the failed flow's link appearing in output —
    # yet the action must still exit 0 and never run the pass/fail gate.
    export FLOW_IDS="uuid-1"
    export WAIT="false"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_success
    # The failure-shaped status was actually fetched on the path we reached.
    assert_output --partial "Checkout Flow"
    # ...but no gating / summary logic ran.
    assert_output --partial "Not waiting for results (wait: false)"
    refute_output --partial "did not pass"
    refute_output --partial "Results Summary"
}

@test "invalid wait value fails fast with a clear error" {
    export FLOW_IDS="uuid-1"
    export WAIT="nope"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Unsupported 'wait' value"
    # Must not have triggered flows with a bad config.
    refute_output --partial "Triggering flows"
}

@test "wait flag is case-insensitive (False)" {
    export FLOW_IDS="uuid-1"
    export WAIT="False"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Not waiting for results (wait: false)"
}

@test "wait defaults to blocking when unset" {
    export FLOW_IDS="uuid-1"
    unset WAIT
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Waiting for results..."
    assert_output --partial "All flows passed"
}

# --- run-flows API errors ---

@test "run-flows API returns HTTP 500" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_STATUS_RUN_FLOWS=500
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Failed to trigger flows"
}

@test "run-flows returns invalid JSON" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS="bad-json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Invalid JSON response from run-flows"
}

@test "run-flows returns null batch_id" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":null,"flow_run_count":0}'
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Failed to retrieve batch ID"
}

@test "run-flows 200 with two errors prints both" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["Your company has no mobile virtual slots. Send limit_to_unmetered_slots false to pay for device time.",{"message":"Second refusal."}]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    assert_line "   - Your company has no mobile virtual slots. Send limit_to_unmetered_slots false to pay for device time."
    assert_line "   - Second refusal."
}

@test "run-flows 200 without errors prints nothing new" {
    export FLOW_IDS="uuid-1"
    for body in '{"batch_id":"batch-001","flow_run_count":2}' '{"batch_id":"batch-001","flow_run_count":2,"errors":[]}'; do
        export MOCK_CURL_BODY_RUN_FLOWS="$body"
        run bash "$ENTRYPOINT"
        assert_success
        refute_output --partial "⚠️"
        refute_output --partial "did not start"
    done
}

@test "run-flows error with a newline and a workflow command prints one line" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["Refused.\n::error::injected","Also refused.\r::warning::injected"]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    assert_line "   - Refused. ::error::injected"
    assert_line "   - Also refused. ::warning::injected"
    refute_line --regexp '^::'
}

@test "run-flows error with an old-style runner command prints no ##[" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["##[add-mask]secret"]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    assert_line "   - # #[add-mask]secret"
    refute_output --partial "##["
}

@test "wait=false prints the run-flows errors before exiting" {
    export FLOW_IDS="uuid-1"
    export WAIT="false"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["First refusal.","Second refusal."]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    assert_line "   - First refusal."
    assert_line "   - Second refusal."
    assert_output --partial "Not waiting for results"
}

# --- Flow results ---

@test "all flows pass exits 0" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "All flows passed"
}

@test "some flows fail exits 1" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "did not pass"
}

@test "summary shows correct pass count" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Flows:   2/2 passed"
}

@test "summary shows failed count when flows fail" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Failed:  1"
}

# Regression: a customer reported a run with 0/72 flows passed and 37
# terminated still exited 0 with "✅ All flows passed!". Terminated flows
# (worker crash, infra issue, manual kill) are not passes — they must
# fail the action so CI surfaces the breakage instead of merging green.
@test "all flows terminated exits 1 (regression)" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_terminated.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Terminated: 2"
    assert_output --partial "did not pass"
    assert_output --partial "terminated: 2"
    refute_output --partial "All flows passed"
}

# API totals exclude skipped flows, but skips still mean a requested flow did
# not pass. Passing flows elsewhere must not hide a setup failure.
@test "passed plus skipped flows exits 1" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_passed_with_skipped.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Skipped: 1"
    assert_output --partial "skipped without a passing retry"
    refute_output --partial "All flows passed"
}

@test "a skip cannot numerically cancel out a failed flow" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_POLL_STATUS
    MOCK_CURL_BODY_POLL_STATUS=$(jq '
      .run_groups[0].runs += [{id: "run-3", name: "Failed setup", status: "failed"}] |
      .run_groups[0].status = "failed" |
      .summary.total_flows = 2 | .summary.failed_flows = 1 |
      .summary.passed_groups = 0 | .summary.failed_groups = 1
    ' "$PROJECT_ROOT/tests/fixtures/poll_passed_with_skipped.json")
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "failed: 1"
    refute_output --partial "All flows passed"
}

# A real-world failing run usually has multiple buckets populated. Lock in
# that the failure-message string surfaces all counts (PR-bot ask).
@test "mixed results (failed+error+terminated+skipped) exits 1 with itemized counts" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_mixed_results.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "did not pass (failed: 1, error: 1, terminated: 1)"
    assert_output --partial "Failed:  1"
    assert_output --partial "Error:   1"
    assert_output --partial "Terminated: 1"
    assert_output --partial "Skipped: 1"
}

# No requested flow passed when every final result is skipped.
@test "all flows skipped exits 1" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "2 flow(s) were skipped without a passing retry"
    refute_output --partial "All flows passed"
}

# Defense in depth: if total_flows is 0 (empty batch / API glitch), the
# action must NOT print "All flows passed (0/0)" and exit 0. This was a
# fail-open class flagged in PR review.
@test "empty batch (TOTAL=0) fails closed instead of claiming success" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_empty_batch.json"
    run bash "$ENTRYPOINT"
    assert_failure
    refute_output --partial "All flows passed"
    assert_output --partial "No flows ran"
}

# Snoozed tests sit outside runs[] and every other count.
@test "passed plus snoozed exits 0 and prints the snoozed count" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_passed_with_snoozed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Snoozed: 1"
    assert_output --partial "All flows passed (1/1) (1 snoozed)."
}

@test "snoozed tests print with a moon line" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_passed_with_snoozed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --regexp '☾ Checkout Flow +SNOOZED'
    [ "$(grep -c 'SNOOZED' <<< "$output")" -eq 1 ]
}

@test "all snoozed exits 0 with 0 ran message" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":0,"snoozed_flow_count":2}'
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_snoozed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "Triggered 0 flow(s) (2 snoozed)"
    assert_output --partial "✅ 0 ran, all 2 snoozed."
    refute_output --partial "No flows ran"
}

@test "wait=false with all snoozed says nothing is running" {
    export FLOW_IDS="uuid-1"
    export WAIT="false"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":0,"snoozed_flow_count":2}'
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_snoozed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "✅ 0 ran, all 2 snoozed."
    refute_output --partial "0 flow(s) are running"
}

@test "snoozed plus failed still exits 1" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_snoozed_and_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Snoozed: 1"
    refute_output --partial "all 1 snoozed"
}

@test "empty batch with no snoozed still refuses success" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_empty_batch.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "No flows ran"
    refute_output --partial "snoozed"
}

@test "response without snoozed fields behaves as before" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_passed_with_skipped.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Triggered 2 flow(s)"
    assert_output --partial "skipped without a passing retry"
    refute_output --partial "snoozed"
    refute_output --partial "SNOOZED"
}

# The API excludes skips from total; passed must never exceed that total.
@test "inconsistent counters (PASSED > TOTAL) fails closed with a sensible message" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_inconsistent_counters.json"
    run bash "$ENTRYPOINT"
    assert_failure
    refute_output --partial "All flows passed"
    assert_output --partial "Inconsistent run summary"
    refute_output --regexp '❌ -[0-9]+ flow'
}

@test "web platform flow payload uses app_id not bundle_id" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"app_id"'
}

# --- Per-run web dependency overrides ---

@test "web run omits dependencies when input is omitted" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/curl-payloads"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e 'has("dependencies") | not' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
    run jq -e 'has("dependencies") | not' "$MOCK_CURL_CAPTURE_DIR/UPLOAD_WEB.json"
    assert_success
}

@test "web run sends explicit empty dependencies array" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export DEPENDENCIES='[]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/curl-payloads"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e '.dependencies == []' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
    run jq -e '.dependencies == []' "$MOCK_CURL_CAPTURE_DIR/UPLOAD_WEB.json"
    assert_success
}

@test "web run preserves dependency IDs and build pins as JSON" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export LABELS="smoke"
    export DEPENDENCIES='["11111111-1111-1111-1111-111111111111",{"app_id":"22222222-2222-2222-2222-222222222222","app_build_id":"33333333-3333-3333-3333-333333333333"}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/curl-payloads"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e '.dependencies == ["11111111-1111-1111-1111-111111111111",{"app_id":"22222222-2222-2222-2222-222222222222","app_build_id":"33333333-3333-3333-3333-333333333333"}]' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
    run jq -e '.dependencies == ["11111111-1111-1111-1111-111111111111",{"app_id":"22222222-2222-2222-2222-222222222222","app_build_id":"33333333-3333-3333-3333-333333333333"}]' \
        "$MOCK_CURL_CAPTURE_DIR/UPLOAD_WEB.json"
    assert_success
}

@test "web upload forwards dependency override to backend automations" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export LABELS="smoke"
    export DEPENDENCIES='[{"app_id":"22222222-2222-2222-2222-222222222222","app_build_id":"33333333-3333-3333-3333-333333333333"}]'
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/curl-payloads"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"

    run bash "$ENTRYPOINT"

    assert_success
    run jq -e '.dependencies == [{"app_id":"22222222-2222-2222-2222-222222222222","app_build_id":"33333333-3333-3333-3333-333333333333"}]' \
        "$MOCK_CURL_CAPTURE_DIR/UPLOAD_WEB.json"
    assert_success
}

# --- Browser engine selection (web only) ---

@test "web payload includes web_browser when WEB_BROWSER is set" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="firefox"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"web_browser": "firefox"'
}

@test "web payload omits web_browser when WEB_BROWSER is empty (backend default)" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER=""
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial '"web_browser"'
}

@test "mobile payload never includes web_browser even when WEB_BROWSER is set" {
    export PLATFORM="android"
    export BUNDLE_ID="com.example.app"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="firefox"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    # Sanity check that we actually reached the run-flows step (otherwise an
    # early-exit would make `refute_output` pass vacuously).
    assert_output --partial "Running Flows"
    # And the warning fires so users see the silent-drop avoided.
    assert_output --partial "'web-browser' is web-only"
    # web_browser is only meaningful for web; mobile must not leak it.
    refute_output --partial '"web_browser"'
}

@test "validation rejects unknown web-browser values with a clear error" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="firfox"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Unsupported 'web-browser' value"
    # Did not reach the API call.
    refute_output --partial "Triggering flows"
}

@test "invalid web-browser on mobile warns but doesn't hard-fail (cursor[bot] regression)" {
    # Regression for cursor[bot] Medium finding: validation must NOT run on
    # mobile platforms — action.yml + README document web-browser as
    # "ignored for mobile", so a typo there should warn-and-continue, not
    # hard-fail the upload. Previously the validation block ran
    # unconditionally and a misconfigured matrix workflow with
    # `web-browser: firfox` + `platform: android` would fail the upload.
    export PLATFORM="android"
    export BUNDLE_ID="com.example.app"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="firfox"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    # The warning fires.
    assert_output --partial "'web-browser' is web-only"
    # And we proceed to the upload + run-flows step (mobile contract).
    assert_output --partial "Running Flows"
    # And we did NOT hard-fail with the validation error.
    refute_output --partial "Unsupported 'web-browser' value"
    # And the mobile payload still doesn't leak web_browser into the API call.
    refute_output --partial '"web_browser"'
}

@test "validation accepts web-browser aliases (chrome, msedge)" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="msedge"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    # Forwarded as-is; the backend's normalize_web_browser maps to canonical.
    assert_output --partial '"web_browser": "msedge"'
}

@test "validation accepts webkit" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
    export FLOW_IDS="uuid-1"
    export WEB_BROWSER="WebKit"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"web_browser": "WebKit"'
}

@test "suite teardown failure is allowed when every flow passed" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_teardown_failure.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "All flows passed (2/2)"
}

@test "setup failure with skipped flows fails CI" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_setup_failure.json"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "skipped without a passing retry"
    refute_output --partial "All flows passed"
}

@test "empty failed setup is not hidden by another suite passing" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_POLL_STATUS
    MOCK_CURL_BODY_POLL_STATUS=$(jq '
      .run_groups += [{name: "Failed setup", status: "error", runs: []}] |
      .summary.total_groups += 1 | .summary.failed_groups = 1
    ' "$PROJECT_ROOT/tests/fixtures/poll_all_passed.json")
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Suite execution did not complete all requested flows"
}

@test "passing retry reported as passed by API allows CI to pass" {
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_SEQUENCE_DIR="$BATS_TEST_TMPDIR/retry"
    export MOCK_POLL_RESPONSE_COUNTER_FILE="$BATS_TEST_TMPDIR/polls"
    mkdir -p "$MOCK_POLL_RESPONSE_SEQUENCE_DIR"
    # Initial link fetch, then an unfinished poll with skipped original runs.
    jq '.is_complete = false' "$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json" > "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/1.json"
    cp "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/1.json" "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/2.json"
    # The API folds passing retries into the final logical flow results.
    cp "$PROJECT_ROOT/tests/fixtures/poll_all_passed.json" "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/3.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "SKIPPED"
    assert_output --partial "All flows passed (2/2)"
}

@test "suite cancellation fails even when completed flows passed" {
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_BODY_POLL_STATUS
    MOCK_CURL_BODY_POLL_STATUS=$(jq '.run_groups[0].status = "terminated"' "$PROJECT_ROOT/tests/fixtures/poll_all_passed.json")
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Suite execution did not complete all requested flows"
}
