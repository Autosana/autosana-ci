#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export MOCK_CURL_CAPTURE_DIR="$BATS_TEST_TMPDIR/requests"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_use_web() {
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://preview.example.com"
}

_assert_run_request() {
    run jq -e "$1" "$MOCK_CURL_CAPTURE_DIR/RUN_FLOWS.json"
    assert_success
}

@test "web: true sends headed as a JSON boolean" {
    _use_web
    export WEB_HEADED="True"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_request '.headed == true'
}

@test "web: headed is sent beside web-browser" {
    _use_web
    export WEB_HEADED="true"
    export WEB_BROWSER="edge"

    run bash "$ENTRYPOINT"

    assert_success
    _assert_run_request '.headed == true and .web_browser == "edge"'
}

@test "web: false and empty never send headed" {
    _use_web
    for value in false ""; do
        export WEB_HEADED="$value"

        run bash "$ENTRYPOINT"

        assert_success
        _assert_run_request 'has("headed") | not'
    done
}

@test "web: an unknown value fails with a clear error" {
    _use_web
    export WEB_HEADED="yes"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "'web-headed' must be true or false"
    refute_output --partial "Web URL registered successfully"
}

@test "web: firefox and webkit fail before registering" {
    _use_web
    export WEB_HEADED="true"
    for browser in firefox WebKit; do
        export WEB_BROWSER="$browser"

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial "'web-headed' works with chrome, chromium, and edge, not '$browser'"
        refute_output --partial "Web URL registered successfully"
    done
}

@test "web: true without a test selector warns that it is ignored" {
    _use_web
    export FLOW_IDS=""
    export WEB_HEADED="true"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "'web-headed' applies only when tests are selected"
}

@test "android: true is ignored with a warning and never sent" {
    export WEB_HEADED="true"

    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "'web-headed' is web-only"
    _assert_run_request 'has("headed") | not'
}

@test "android: the default false prints no warning" {
    export WEB_HEADED="false"

    run bash "$ENTRYPOINT"

    assert_success
    refute_output --partial "'web-headed'"
}
