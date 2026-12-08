#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/requests"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_assert_refused_before_upload() {
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "$1"
    refute_output --partial "Starting upload process"
    refute_output --partial "Registering web build"
    refute_output --partial "Triggering flows"
    [ ! -e "$MOCK_CURL_CAPTURE_DIR" ]
}

# The run request carries exactly this device and the selector fields in $2.
_assert_run_on_image() {
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e --arg image "$1" "
      .device == {image: \$image} and (has(\"devices\") | not) and ($2)
    " "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

_web_step() {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://example.com"
}

@test "flow-ids: the run request names the device image" {
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.flow_ids == ["uuid-1"] and .platform == "android"'
}

@test "suite-ids: the run request names the device image" {
    export FLOW_IDS=""
    export SUITE_IDS="suite-1,suite-2"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.suite_ids == ["suite-1", "suite-2"] and .flow_ids == []'
}

@test "labels: the run request names the device image" {
    export FLOW_IDS=""
    export LABELS="smoke, regression"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.labels == ["smoke", "regression"]'
}

@test "folder-ids: the run request names the device image" {
    export FLOW_IDS=""
    export FOLDER_IDS="folder-1"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.folder_ids == ["folder-1"]'
}

@test "flow-keys, suite-keys and folder-paths: the run request names the device image" {
    export FLOW_IDS=""
    export FLOW_KEYS="auth/login"
    export SUITE_KEYS="checkout"
    export FOLDER_PATHS="Auth/Onboarding"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '
      .flow_keys == ["auth/login"] and .suite_keys == ["checkout"]
      and .folder_paths == ["Auth/Onboarding"] and (has("flow_ids") | not)'
}

@test "no build-path: a run on the build already uploaded names the device image" {
    export BUILD_PATH=""
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.flow_ids == ["uuid-1"]'
    refute [ -e "$MOCK_CURL_CAPTURE_DIR/START_UPLOAD.json" ]
}

@test "a name with spaces, quotes, and a backslash is sent escaped, with its case kept" {
    export DEVICE_IMAGE=$'Amrit\'s "Signed-in" \\ Wallet $HOME'
    _assert_run_on_image "$DEVICE_IMAGE" 'true'
}

@test "whitespace around the name is trimmed" {
    export DEVICE_IMAGE=$'  Signed-in wallet \t'
    _assert_run_on_image "Signed-in wallet" 'true'
}

@test "the default physical-device false does not conflict with device-image" {
    export PHYSICAL_DEVICE=" False "
    export DEVICE_MODEL="   "
    export DEVICES=$'\n\t'
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" 'true'
}

@test "without device-image the run request has no device" {
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e '(has("device") | not) and (has("devices") | not)' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "a whitespace-only device-image is refused" {
    export DEVICE_IMAGE=$' \t '
    _assert_refused_before_upload "'device-image' is blank"
}

@test "ios: device-image is refused before upload" {
    export PLATFORM="ios"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.ipa"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_refused_before_upload "'device-image' is supported only for Android and web runs."
    assert_output --partial "Device images are Android emulators and web browsers. Remove it from this 'ios' step."
}

@test "web: the run request names the browser image and no browser" {
    _web_step
    export DEVICE_IMAGE="Signed-in wallet"
    _assert_run_on_image "Signed-in wallet" '
      .flow_ids == ["uuid-1"] and .app_id == "my-app" and (has("web_browser") | not)'
}

@test "web: suite-keys and labels runs name the browser image" {
    _web_step
    export FLOW_IDS=""
    export SUITE_KEYS="checkout"
    export DEVICE_IMAGE="signed-in-wallet"
    _assert_run_on_image "signed-in-wallet" '.suite_keys == ["checkout"] and (has("web_browser") | not)'

    export SUITE_KEYS=""
    export LABELS="smoke"
    _assert_run_on_image "signed-in-wallet" '.labels == ["smoke"] and (has("web_browser") | not)'
}

@test "web: dependencies are sent beside the browser image" {
    _web_step
    export DEVICE_IMAGE="signed-in-wallet"
    export DEPENDENCIES='["11111111-1111-4111-8111-111111111111"]'
    _assert_run_on_image "signed-in-wallet" '.dependencies == ["11111111-1111-4111-8111-111111111111"]'
}

@test "web: without device-image the run request keeps web-browser and has no device" {
    _web_step
    export WEB_BROWSER="firefox"
    run bash "$ENTRYPOINT"
    assert_success
    run jq -e '.web_browser == "firefox" and (has("device") | not)' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "web: device-image cannot be combined with web-browser" {
    _web_step
    export DEVICE_IMAGE="signed-in-wallet"
    export WEB_BROWSER="chrome"
    _assert_refused_before_upload "'device-image' cannot be combined with 'web-browser'"
    assert_output --partial "A browser image runs in the browser it was saved from. Remove 'web-browser' from this step."
}

@test "web: device-image cannot be combined with a device input" {
    _web_step
    export DEVICE_IMAGE="signed-in-wallet"
    export DEVICE_MODEL="latest"
    _assert_refused_before_upload "'device-image' cannot be combined with 'device-model'"
}

@test "web: a registration-only step warns that device-image is ignored" {
    _web_step
    export FLOW_IDS=""
    export DEVICE_IMAGE="signed-in-wallet"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  'device-image' applies only when tests are selected; ignoring it"
    [ ! -e "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json" ]
}

@test "android: web-browser is still ignored beside device-image" {
    export DEVICE_IMAGE="signed-in-wallet"
    export WEB_BROWSER="firefox"
    _assert_run_on_image "signed-in-wallet" '.platform == "android" and (has("web_browser") | not)'
}

@test "chrome-extension: device-image is refused before upload" {
    export PLATFORM="chrome-extension"
    export BUNDLE_ID="my-extension"
    export BUILD_PATH="$BATS_TEST_TMPDIR/extension.zip"
    export FLOW_IDS=""
    export DEVICE_IMAGE="signed-in-wallet"
    touch "$BUILD_PATH"
    _assert_refused_before_upload "'device-image' is supported only for Android and web runs."
}

@test "device-image cannot be combined with physical-device true" {
    export DEVICE_IMAGE="signed-in-wallet"
    export PHYSICAL_DEVICE=" TRUE "
    _assert_refused_before_upload "'device-image' cannot be combined with 'physical-device: true'"
    assert_output --partial "A device image is never a real device. Remove 'physical-device' from this step."
}

@test "device-image cannot be combined with another device input" {
    for device_input in \
        "PRIVATE_DEVICE:private-device:QA Pixel" \
        "DEVICES:devices:[{\"physical\": false}, {\"physical\": false}]" \
        "DEVICE_MODEL:device-model:latest" \
        "OS_VERSION:os-version:17" \
        "MODEL_MATCH:model-match:exact" \
        "OS_VERSION_MATCH:os-version-match:similar"; do
        variable="${device_input%%:*}"
        rest="${device_input#*:}"
        export DEVICE_IMAGE="signed-in-wallet"
        export "$variable=${rest#*:}"
        _assert_refused_before_upload "'device-image' cannot be combined with '${rest%%:*}'"
        assert_output --partial "Remove '${rest%%:*}' from this step."
        unset "$variable"
    done
}

@test "upload-only step warns that device-image is ignored" {
    export FLOW_IDS=""
    export DEVICE_IMAGE="signed-in-wallet"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  'device-image' applies only when tests are selected; ignoring it"
    [ ! -e "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json" ]
}
