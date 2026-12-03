#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/requests"
    export MOCK_CURL_CALL_LOG="$BATS_TEST_TMPDIR/calls.log"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_use_web() {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://preview.example.com"
}

_assert_run_sends() {
    run jq -e --argjson p "$1" '.priority == $p and (.priority | type) == "number"' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

_assert_key_absent() {
    run jq -e 'has("priority") | not' "$MOCK_CURL_CAPTURE_DIR/$1.json"
    assert_success
}

@test "android: priority is sent to the run request as a number" {
    export PRIORITY="3"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends 3
    _assert_key_absent CONFIRM_UPLOAD
}

@test "web: priority is sent to the run request as a number" {
    _use_web
    export PRIORITY="3"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends 3
    _assert_key_absent UPLOAD_WEB
}

@test "ios without a build: priority is sent to the run request" {
    export PLATFORM="ios"
    export BUILD_PATH=""
    export PRIORITY="3"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends 3
}

@test "priority accepts 1 and 100" {
    for value in 1 100; do
        export PRIORITY="$value"
        run bash "$ENTRYPOINT"
        assert_success
        _assert_run_sends "$value"
    done
}

@test "priority is trimmed like other inputs" {
    for value in " 3" "3 " $' \t3\n'; do
        export PRIORITY="$value"
        run bash "$ENTRYPOINT"
        assert_success
        _assert_run_sends 3
    done
}

@test "a whitespace-only priority is treated as unset" {
    export PRIORITY=$' \t '

    run bash "$ENTRYPOINT"

    assert_success
    _assert_key_absent RUN_FLOWS
}

@test "android: priority is omitted when the input is empty" {
    run bash "$ENTRYPOINT"

    assert_success
    _assert_key_absent RUN_FLOWS
}

@test "web: priority is omitted when the input is unset" {
    _use_web
    unset PRIORITY

    run bash "$ENTRYPOINT"

    assert_success
    _assert_key_absent RUN_FLOWS
}

@test "invalid priority values fail before any request" {
    for value in "0" "101" "1000" "abc" "2.5" "-1" "03" "1e3" "+3" "3 4"; do
        rm -f "$MOCK_CURL_CALL_LOG"
        export PRIORITY="$value"

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial "❌ ERROR: 'priority' must be a whole number from 1 to 100."
        assert_output --partial "Provided: '$value'"
        [ ! -e "$MOCK_CURL_CALL_LOG" ]
    done
}

@test "upload-only step warns that priority is ignored" {
    export FLOW_IDS=""
    export PRIORITY="3"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  The action ignores 'priority' because this step selects no flow, suite, folder, or label."
    assert_output --partial "Runs that the upload starts use the priority saved on each automation."
    _assert_key_absent CONFIRM_UPLOAD
    [ ! -e "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json" ]
}
