#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export BUILD_PATH=""
    export LABELS="critical"
    export GITHUB_EVENT_NAME="pull_request"
    export GITHUB_EVENT_PATH="$PROJECT_ROOT/tests/fixtures/github_event_pr.json"
    export MOCK_CURL_CALL_LOG="$BATS_TEST_TMPDIR/calls.log"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/payloads"
}

@test "no build-path skips the upload and runs on the commit's build" {
    export PLATFORM="ios"
    export DEVICE_MODEL="iPad Pro 13-inch (M5)"
    export ENVIRONMENT="dev"

    run bash "$ENTRYPOINT"

    assert_success
    run grep -cxE 'START_UPLOAD|UPLOAD_FILE|CONFIRM_UPLOAD' "$MOCK_CURL_CALL_LOG"
    assert_output "0"
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 1 ]
    run jq -c '{ref, repo_full_name, platform, labels, environment, device}' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_output '{"ref":"abcdef0123456789abcdef0123456789abcdef01","repo_full_name":"myorg/myrepo","platform":"ios","labels":["critical"],"environment":"dev","device":{"physical":false,"model":"iPad Pro 13-inch (M5)"}}'
    run jq 'has("app_build_id")' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_output "false"
}

@test "no build-path retries while the commit's build is missing, then passes" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,404,200"

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 3 ]
    assert_output --partial "Waiting for the android build of com.example.app at commit abcdef0123456789abcdef0123456789abcdef01"
    assert_output --partial "Triggered 2 flow(s)"
}

@test "no build-path retries on the build_not_found code whatever the error text" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"Some reworded message"}'

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 2 ]
}

@test "no build-path fails after the wait when no build appears" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "No build for commit abcdef0123456789abcdef0123456789abcdef01"
    assert_output --partial "Upload one with build-path in this job or another job of this workflow."
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 40 ]
}

@test "no build-path waits for another device's app build, then passes" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"Device 2: No app build found for commit '"'"'abcdef012345'"'"'; upload a build for this ref first"}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 2 ]
    assert_output --partial "Waiting for a build at commit abcdef0123456789abcdef0123456789abcdef01 (attempt 1/40): Device 2: No app build found for commit 'abcdef012345'; upload a build for this ref first"
    refute_output --partial "Waiting for the android build of com.example.app"
}

@test "no build-path prints the backend's wait reason as plain text" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"Device 2: 50%s done $(echo injected) `id`"}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial '(attempt 1/40): Device 2: 50%s done $(echo injected) `id`'
}

@test "no build-path names no app when a devices entry names one and the wait reason is empty" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_line "⏳ Waiting for a build at commit abcdef0123456789abcdef0123456789abcdef01 (attempt 1/40)"
    refute_output --partial "Waiting for the android build of com.example.app"
}

@test "no build-path prints a multi-line wait reason on one line" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"a\n::error::injected"}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "(attempt 1/40): a ::error::injected"
    refute_line --regexp '^::error::'
}

@test "no build-path names no app when a devices entry names one and the wait reason is not a string" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":{"code":"x","detail":"Device 2: no build"}}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_line "⏳ Waiting for a build at commit abcdef0123456789abcdef0123456789abcdef01 (attempt 1/40)"
    refute_output --partial "Waiting for the android build of com.example.app"
}

@test "no build-path keeps waiting when the 404 body is not JSON" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='<html>'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 2 ]
    assert_line "⏳ Waiting for a build at commit abcdef0123456789abcdef0123456789abcdef01 (attempt 1/40)"
    refute_output --partial "Waiting for the android build of com.example.app"
}

@test "no build-path explains a missing build when an entry names app_id alone" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404"
    export DEVICES='[{"physical": false}, {"physical": false, "app_id": "v7.12.0"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "A devices entry that names another app needs that app's build at this commit, or an app_build_id."
}

@test "no build-path explains another device's missing build after the wait" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404"
    export PLATFORM="ios"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "A devices entry that names another app needs that app's build at this commit, or an app_build_id."
}

@test "no build-path omits the device app hint when every app has a build ID" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider", "app_build_id": "0a1b2c3d-0000-4000-8000-000000000001"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "No build for commit abcdef0123456789abcdef0123456789abcdef01"
    refute_output --partial "names another app"
}

@test "no build-path does not retry a 404 without the build_not_found code" {
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"No app build found for commit, but no code"}'
    export MOCK_RUN_FLOWS_404_ERROR_CODE=""

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "Failed to trigger flows (HTTP 404)"
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 1 ]
}

@test "build-path set uploads once and does not retry a missing build" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"

    run bash "$ENTRYPOINT"

    assert_failure
    run cat "$MOCK_CURL_CALL_LOG"
    assert_output "$(printf 'START_UPLOAD\nUPLOAD_FILE\nCONFIRM_UPLOAD\nRUN_FLOWS')"
}

@test "build-path set waits for another device's app build, then starts the run" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "Triggered 2 flow(s)"
    run grep -vx POLL_STATUS "$MOCK_CURL_CALL_LOG"
    assert_output "$(printf 'START_UPLOAD\nUPLOAD_FILE\nCONFIRM_UPLOAD\nRUN_FLOWS\nRUN_FLOWS')"
}

@test "build-path set does not name the uploaded app while another device's build is missing" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{}'
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_success
    assert_line "⏳ Waiting for a build at commit abcdef0123456789abcdef0123456789abcdef01 (attempt 1/40)"
    refute_output --partial "Waiting for the android build of com.example.app"
}

@test "build-path set gives up on another device's app build without the upload hint" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404"
    export DEVICES='[{"physical": false}, {"physical": false, "bundle_id": "com.example.rider"}]'

    run bash "$ENTRYPOINT"

    assert_failure
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 40 ]
    assert_output --partial "After 10 minutes, a devices entry's app still has no build at commit abcdef0123456789abcdef0123456789abcdef01."
    refute_output --partial "No build for commit"
    assert_output --partial "A devices entry that names another app needs that app's build at this commit, or an app_build_id."
    refute_output --partial "Upload one with build-path"
}

@test "build-path set keeps today's upload, confirm and run sequence" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"

    run bash "$ENTRYPOINT"

    assert_success
    run grep -vx POLL_STATUS "$MOCK_CURL_CALL_LOG"
    assert_output "$(printf 'START_UPLOAD\nUPLOAD_FILE\nCONFIRM_UPLOAD\nRUN_FLOWS')"
}

@test "build-path set waits when a devices entry selects another platform without app_build_id" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export MOCK_RUN_FLOWS_404_BODY='{"detail":"Device 2: No app build found"}'
    export DEVICES='[{"physical": false}, {"physical": false, "platform": "ios"}]'

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 2 ]
    assert_output --partial "(attempt 1/40): Device 2: No app build found"
}

@test "no build-path warns about upload-only inputs it ignores" {
    export APP_NAME="My App"
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING="true"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "'name' applies only to uploads"
    assert_output --partial "'enable-ios-resigning-compatibility' applies only to uploads"
    assert_output --partial "'enable-ios-keychain-access-group-remapping' applies only to uploads"
}
