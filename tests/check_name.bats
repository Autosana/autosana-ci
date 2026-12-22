#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/requests"
    export MOCK_CURL_CALL_LOG="$BATS_TEST_TMPDIR/calls.log"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_assert_run_sends() {
    run jq -e --arg name "$1" '.check_name == $name' "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

_assert_key_absent() {
    run jq -e 'has("check_name") | not' "$MOCK_CURL_CAPTURE_DIR/$1.json"
    assert_success
}

@test "android: check-name is sent to the run request only" {
    export CHECK_NAME="E2E Android"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends "E2E Android"
    _assert_key_absent CONFIRM_UPLOAD
}

@test "web: check-name is sent to the run request only" {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://preview.example.com"
    export CHECK_NAME="  E2E \"web\"  "

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends 'E2E "web"'
    _assert_key_absent UPLOAD_WEB
}

@test "check-name is omitted when it is empty or only spaces" {
    for value in "" $' \t '; do
        export CHECK_NAME="$value"
        run bash "$ENTRYPOINT"
        assert_success
        _assert_key_absent RUN_FLOWS
    done
}

@test "wait=false says that the check shows the result" {
    export CHECK_NAME="E2E Android"
    export WAIT="false"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-1","flow_run_count":1,"check":{"name":"E2E Android","url":"https://github.com/myorg/myrepo/runs/555"}}'

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "GitHub check: https://github.com/myorg/myrepo/runs/555"
    assert_output --partial "The GitHub check 'E2E Android' on commit"
}

@test "a missing check is reported" {
    export CHECK_NAME="E2E Android"
    export WAIT="false"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  Autosana did not create the GitHub check 'E2E Android', so the result will not show on the commit."
    refute_output --partial "shows the result when they finish"
}

@test "wait=false promises no check without a check-name" {
    export WAIT="false"

    run bash "$ENTRYPOINT"

    assert_success
    refute_output --partial "GitHub check"
}

@test "an unusable check-name fails before any request" {
    for value in $'two\nlines' "$(printf 'x%.0s' {1..256})"; do
        rm -f "$MOCK_CURL_CALL_LOG"
        export CHECK_NAME="$value"

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial "❌ ERROR: 'check-name' must be one line of text, at most 255 characters."
        [ ! -e "$MOCK_CURL_CALL_LOG" ]
    done
}

@test "upload-only step warns that check-name is ignored" {
    export FLOW_IDS=""
    export CHECK_NAME="E2E Android"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  The action ignores 'check-name' because this step selects no flow, suite, folder, or label."
    [ ! -e "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json" ]
}
