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
    run jq -e --argjson choice "$1" \
        '.limit_to_unmetered_slots == $choice and (.limit_to_unmetered_slots | type) == "boolean"' \
        "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

_assert_key_absent() {
    run jq -e 'has("limit_to_unmetered_slots") | not' "$MOCK_CURL_CAPTURE_DIR/$1.json"
    assert_success
}

@test "android: true is sent as a JSON boolean" {
    export LIMIT_TO_UNMETERED_SLOTS="true"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends true
}

@test "android: false is sent as a JSON boolean" {
    export LIMIT_TO_UNMETERED_SLOTS="false"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends false
}

@test "web: true is sent as a JSON boolean" {
    _use_web
    export LIMIT_TO_UNMETERED_SLOTS="true"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends true
}

@test "web: false is sent as a JSON boolean" {
    _use_web
    export LIMIT_TO_UNMETERED_SLOTS="false"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_sends false
}

@test "flow-keys: the run request at the commit sends the choice" {
    export FLOW_IDS=""
    export FLOW_KEYS="auth/login"
    for platform in android web; do
        [ "$platform" = "web" ] && _use_web
        export LIMIT_TO_UNMETERED_SLOTS="true"

        run bash "$ENTRYPOINT"

        assert_success
        _assert_run_sends true
    done
}

@test "ios without a build: the retried run request still sends the choice" {
    export PLATFORM="ios"
    export BUILD_PATH=""
    export MOCK_RUN_FLOWS_STATUS_SEQUENCE="404,200"
    export LIMIT_TO_UNMETERED_SLOTS="true"

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(grep -cx RUN_FLOWS "$MOCK_CURL_CALL_LOG")" -eq 2 ]
    _assert_run_sends true
}

@test "omitted: the key is absent from the run request" {
    for platform in android web; do
        [ "$platform" = "web" ] && _use_web
        for value in "" $' \t '; do
            export LIMIT_TO_UNMETERED_SLOTS="$value"

            run bash "$ENTRYPOINT"

            assert_success
            refute_output --partial "limit-to-unmetered-slots"
            _assert_key_absent RUN_FLOWS
        done
    done
    unset LIMIT_TO_UNMETERED_SLOTS
    run bash "$ENTRYPOINT"
    assert_success
    _assert_key_absent RUN_FLOWS
}

@test "the key is never sent to the upload requests" {
    export LIMIT_TO_UNMETERED_SLOTS="true"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_key_absent START_UPLOAD
    _assert_key_absent CONFIRM_UPLOAD

    _use_web
    run bash "$ENTRYPOINT"

    assert_success
    _assert_key_absent UPLOAD_WEB
}

@test "TRUE and ' true ' are accepted" {
    for value in "TRUE" " true " $'\ttrue\n'; do
        export LIMIT_TO_UNMETERED_SLOTS="$value"
        run bash "$ENTRYPOINT"
        assert_success
        _assert_run_sends true
    done
    export LIMIT_TO_UNMETERED_SLOTS=" False "
    run bash "$ENTRYPOINT"
    assert_success
    _assert_run_sends false
}

@test "yes is refused with exit 1" {
    for value in "yes" "1" "no" "0" "on" "truee"; do
        rm -f "$MOCK_CURL_CALL_LOG"
        export LIMIT_TO_UNMETERED_SLOTS="$value"

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial "❌ ERROR: 'limit-to-unmetered-slots' must be true or false."
        assert_output --partial "Provided: '$value'"
        [ ! -e "$MOCK_CURL_CALL_LOG" ]
    done
}

@test "without a selector the action warns and still succeeds" {
    export FLOW_IDS=""
    export LIMIT_TO_UNMETERED_SLOTS="true"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "⚠️  The action ignores 'limit-to-unmetered-slots' because this step selects no flow, suite, folder, or label."
    assert_output --partial "   Runs that the upload starts follow your company's setting."
    _assert_key_absent CONFIRM_UPLOAD
    [ ! -e "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json" ]
}

@test "a refused limited run fails and prints the server's sentence" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_STATUS_RUN_FLOWS="403"
    export MOCK_CURL_BODY_RUN_FLOWS='{"detail":{"detail":"Your company has no mobile virtual slots. Send limit_to_unmetered_slots false to pay for device time.","code":"UNMETERED_SLOTS_EXCEEDED","pool":"mobile_virtual","requested":1,"slots":0}}'

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "❌ ERROR: Failed to trigger flows (HTTP 403)"
    assert_output --partial "Send limit_to_unmetered_slots false to pay for device time."
}
