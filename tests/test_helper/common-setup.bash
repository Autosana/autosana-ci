#!/usr/bin/env bash

_common_setup() {
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." >/dev/null 2>&1 && pwd)"

    load "$PROJECT_ROOT/tests/lib/bats-support/load"
    load "$PROJECT_ROOT/tests/lib/bats-assert/load"
    ENTRYPOINT="$PROJECT_ROOT/entrypoint.sh"

    # Put mocks at the front of PATH so they shadow real commands
    PATH="$PROJECT_ROOT/tests/mocks:$PATH"
    export PATH

    # Default environment variables that entrypoint.sh expects
    export AUTOSANA_KEY="test-api-key-1234567890"
    export PLATFORM="android"
    export BUNDLE_ID="com.example.app"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export APP_ID=""
    export URL=""
    export APP_NAME=""
    export ENVIRONMENT=""
    export LOCATION=""
    export AUTOSANA_API_URL="http://mock-api.local"
    export VARIABLES=""
    export ENABLE_IOS_RESIGNING_COMPATIBILITY=""
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING=""
    export SUITE_IDS=""
    export FLOW_IDS=""
    export SUITE_KEYS=""
    export FLOW_KEYS=""
    export LABELS=""
    export FOLDER_IDS=""
    export FOLDER_PATHS=""
    export DEPENDENCIES=""
    export PHYSICAL_DEVICE="false"
    export DEVICE_MODEL=""
    export OS_VERSION=""
    export DEVICES=""
    export PRIVATE_DEVICE=""
    export DEVICE_IMAGE=""
    export MAX_CONCURRENCY=""
    export PRIORITY=""
    export CHECK_NAME=""
    export LIMIT_TO_UNMETERED_SLOTS=""
    # Default to the blocking (wait) behavior so existing tests assert on the
    # full poll + summary path. No-wait tests override this explicitly.
    export WAIT="true"
    # Initialize WEB_BROWSER explicitly so a stray value in the outer shell
    # (developer's local env, CI runner inheriting from a parent process)
    # doesn't leak into tests that don't override it. Validation in
    # entrypoint.sh exits 1 on unrecognized values for web platforms, so an
    # uninitialized WEB_BROWSER like "develop" or "main" could otherwise
    # cause spurious failures across most tests.
    export WEB_BROWSER=""

    export INPUT_COMMIT_SHA="" INPUT_BRANCH_NAME="" INPUT_REPO_FULL_NAME=""

    # GitHub env vars (mocked)
    export GITHUB_ACTIONS=""
    export GITHUB_EVENT_NAME="push"
    export GITHUB_EVENT_PATH="$PROJECT_ROOT/tests/fixtures/github_event_push.json"
    export GITHUB_SHA="abc123def456"
    export GITHUB_HEAD_REF=""
    export GITHUB_REF_NAME="main"
    export GITHUB_REPOSITORY="myorg/myrepo"

    # Reset mock overrides
    unset MOCK_CURL_STATUS_START_UPLOAD
    unset MOCK_CURL_STATUS_CONFIRM_UPLOAD
    unset MOCK_CURL_STATUS_UPLOAD_WEB
    unset MOCK_CURL_STATUS_UPLOAD_FILE
    unset MOCK_CURL_STATUS_RUN_FLOWS
    unset MOCK_CURL_STATUS_POLL_STATUS
    unset MOCK_CURL_BODY_START_UPLOAD
    unset MOCK_CURL_BODY_CONFIRM_UPLOAD
    unset MOCK_CURL_BODY_UPLOAD_WEB
    unset MOCK_CURL_BODY_UPLOAD_FILE
    unset MOCK_CURL_BODY_RUN_FLOWS
    unset MOCK_CURL_BODY_POLL_STATUS
    unset MOCK_POLL_RESPONSE_FILE
    unset MOCK_POLL_RESPONSE_SEQUENCE_DIR
    unset MOCK_POLL_RESPONSE_COUNTER_FILE
    unset MOCK_CURL_CALL_LOG
    unset MOCK_RUN_FLOWS_STATUS_SEQUENCE
    unset MOCK_RUN_FLOWS_404_BODY
    unset MOCK_RUN_FLOWS_404_ERROR_CODE
    unset MOCK_GIT_FAIL
    unset MOCK_GIT_SHA
}
