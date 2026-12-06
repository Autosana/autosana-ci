#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/outputs"
    export RUNNER_TEMP="$BATS_TEST_TMPDIR"
}

# --- wait: true ---

@test "passing run publishes status and counts" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    run cat "$GITHUB_OUTPUT"
    assert_line "batch-id=batch-001"
    assert_line "status=passed"
    assert_line "passed-count=2"
    assert_line "failed-count=0"
    assert_line "skipped-count=0"
    assert_line "total-count=2"
    assert_line "results-path=$RUNNER_TEMP/autosana-results-batch-001.json"
}

@test "failing run publishes status failed and still exits 1" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure 1
    run cat "$GITHUB_OUTPUT"
    assert_line "status=failed"
    assert_line --regexp '^failed-count=[1-9][0-9]*$'
}

@test "run with only errored flows publishes status error" {
    export MOCK_CURL_BODY_POLL_STATUS='{"is_complete":true,"run_groups":[],"summary":{"total_groups":1,"passed_groups":0,"total_flows":1,"passed_flows":0,"failed_flows":0,"error_flows":1,"terminated_flows":0,"skipped_flows":0}}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    run cat "$GITHUB_OUTPUT"
    assert_line "status=error"
    assert_line "failed-count=0"
}

@test "skipped flows are counted and the run is reported as failed" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_skipped.json"
    run bash "$ENTRYPOINT"
    assert_failure 1
    run cat "$GITHUB_OUTPUT"
    assert_line "status=failed"
    assert_line "skipped-count=2"
    assert_line "passed-count=0"
    assert_line "total-count=0"
}

@test "results file holds the raw final status response as valid JSON" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_mixed_results.json"
    run bash "$ENTRYPOINT"
    assert_failure 1
    results_file="$RUNNER_TEMP/autosana-results-batch-001.json"
    [ -f "$results_file" ]
    jq -e . "$results_file" > /dev/null
    # Nothing is stripped from the response.
    [ "$(jq -S . "$results_file")" = "$(jq -S . "$MOCK_POLL_RESPONSE_FILE")" ]
}

@test "results file is not echoed to the log" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_mixed_results.json"
    run bash "$ENTRYPOINT"
    refute_output --partial '"is_complete"'
    refute_output --partial '"run_groups"'
}

# --- wait: false ---

@test "wait false publishes status triggered with empty counts and no results file" {
    export WAIT="false"
    run bash "$ENTRYPOINT"
    assert_success
    run cat "$GITHUB_OUTPUT"
    assert_line "batch-id=batch-001"
    assert_line "status=triggered"
    assert_line "passed-count="
    assert_line "failed-count="
    assert_line "skipped-count="
    assert_line "total-count="
    assert_line "results-path="
    [ ! -e "$RUNNER_TEMP/autosana-results-batch-001.json" ]
}

# --- Regression ---

@test "without GITHUB_OUTPUT the run behaves as before" {
    unset GITHUB_OUTPUT
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial "All flows passed (2/2)"
}

@test "exit codes and summary logging are unchanged" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    run bash "$ENTRYPOINT"
    assert_failure 1
    assert_output --partial "Results Summary"
    assert_output --partial "flow(s) did not pass"
}

@test "failed dispatch publishes no result outputs" {
    export MOCK_CURL_STATUS_RUN_FLOWS=422
    run bash "$ENTRYPOINT"
    assert_failure
    [ ! -e "$GITHUB_OUTPUT" ]
}
