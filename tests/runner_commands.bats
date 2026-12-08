#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_token() {
    printf '%s\n' "$output" | sed -n 's/^::stop-commands::\(autosana-[0-9a-f]\{32\}\)$/\1/p' | head -1
}

@test "outside GitHub Actions the log has no stop-commands line" {
    run bash "$ENTRYPOINT"

    assert_success
    refute_output --partial "::stop-commands::"
}

@test "on GitHub Actions runner commands stop on the first line and restart on the last" {
    export GITHUB_ACTIONS="true"

    run bash "$ENTRYPOINT"

    assert_success
    token=$(_token)
    [ -n "$token" ]
    assert_equal "${lines[0]}" "::stop-commands::$token"
    assert_equal "${lines[${#lines[@]}-1]}" "::$token::"
}

@test "a failed step still restarts runner commands" {
    export GITHUB_ACTIONS="true"
    export PLATFORM="windows"

    run bash "$ENTRYPOINT"

    assert_failure
    token=$(_token)
    [ -n "$token" ]
    assert_equal "${lines[${#lines[@]}-1]}" "::$token::"
}

@test "every run gets a new token" {
    export GITHUB_ACTIONS="true"

    run bash "$ENTRYPOINT"
    first=$(_token)
    run bash "$ENTRYPOINT"

    [ -n "$first" ]
    [ "$first" != "$(_token)" ]
}

@test "the action's own warning is issued between a restart and a new stop" {
    export GITHUB_ACTIONS="true"
    export PLATFORM="web"
    export APP_ID="my-app"
    export URL="https://preview.example.com"
    export MOCK_CURL_BODY_UPLOAD_WEB_BUILD='{"status":"ok"}'

    run bash "$ENTRYPOINT"

    assert_success
    first=$(_token)
    warning_at=$(printf '%s\n' "$output" | grep -n '^::warning::Registration did not return build_id' | cut -d: -f1)
    [ -n "$warning_at" ]
    assert_equal "$(printf '%s\n' "$output" | sed -n "$((warning_at - 1))p")" "::$first::"
    run bash -c 'printf "%s\n" "$1" | sed -n "$2p"' _ "$output" "$((warning_at + 1))"
    assert_output --regexp '^::stop-commands::autosana-[0-9a-f]{32}$'
}

@test "a skipped run prints the first line of why the run never started" {
    poll="$BATS_TEST_TMPDIR/poll.json"
    jq '.run_groups[0].runs[0].error_message = "Didn'"'"'t start: not enough unmetered slots.\nSecond line."' \
        "$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json" > "$poll"
    export MOCK_POLL_RESPONSE_FILE="$poll"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_line "      Didn't start: not enough unmetered slots."
    refute_output --partial "Second line."
}

@test "a skipped run with no reason prints no empty line under the run" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "SKIPPED"
    refute_line --regexp '^ +$'
}

@test "a skip reason that is not text does not end the run early" {
    poll="$BATS_TEST_TMPDIR/poll.json"
    jq '.run_groups[0].runs[0].error_message = {"code": 7} | .run_groups[0].runs[1].error_message = 42' \
        "$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json" > "$poll"
    export MOCK_POLL_RESPONSE_FILE="$poll"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "Checkout Flow"
    assert_output --partial "2 flow(s) were skipped without a passing retry"
}
