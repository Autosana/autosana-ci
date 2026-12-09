#!/usr/bin/env bats

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export FLOW_IDS="uuid-1"
    export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/outputs"
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_passed.json"
}

_run_response_with_errors() {
    export MOCK_CURL_BODY_RUN_FLOWS
    MOCK_CURL_BODY_RUN_FLOWS=$(jq -cn --argjson errors "$1" '{batch_id: "batch-001", flow_run_count: 2, errors: $errors}')
}

_line_number_of() {
    grep -nF -m1 -- "$1" <<< "$output" | cut -d: -f1
}

@test "reasons print after the batch ID and before the flow links" {
    _run_response_with_errors '["Device 2 app has no build at this commit.", "Suite Smoke has no tests."]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    batch=$(_line_number_of "   Batch ID: batch-001")
    header=$(_line_number_of "❌ ERROR: Autosana did not start 2 requested test(s) or suite(s):")
    first=$(_line_number_of "   - Device 2 app has no build at this commit.")
    second=$(_line_number_of "   - Suite Smoke has no tests.")
    links=$(_line_number_of "📋 Flows:")
    [ -n "$batch" ] && [ -n "$links" ]
    [ "$batch" -lt "$header" ]
    [ "$header" -lt "$first" ]
    [ "$first" -lt "$second" ]
    [ "$second" -lt "$links" ]
}

@test "tests Autosana did not start fail the step after the started tests pass" {
    _run_response_with_errors '["Device 2 app com.example.other has no build at commit abc123.", "Suite Smoke has no tests."]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "❌ ERROR: Autosana did not start 2 requested test(s) or suite(s):"
    assert_output --partial "   - Device 2 app com.example.other has no build at commit abc123."
    assert_output --partial "   - Suite Smoke has no tests."
    assert_output --partial "📋 Flows:"
    assert_output --partial "All flows passed (2/2)."
    assert_line "❌ ERROR: This step fails because Autosana did not start 2 requested test(s) or suite(s)."
    run cat "$GITHUB_OUTPUT"
    assert_output "batch-id=batch-001"
}

@test "tests Autosana did not start fail a wait false step" {
    export WAIT="false"
    _run_response_with_errors '["Device 2 app has no build at this commit."]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "   - Device 2 app has no build at this commit."
    assert_output --partial "2 flow(s) are running on Autosana"
    assert_line "❌ ERROR: This step fails because Autosana did not start 1 requested test(s) or suite(s)."
    run cat "$GITHUB_OUTPUT"
    assert_output "batch-id=batch-001"
}

@test "tests Autosana did not start fail a step whose started tests are all snoozed" {
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":0,"snoozed_flow_count":2,"errors":["Suite Smoke has no tests."]}'
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_snoozed.json"

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "✅ 0 ran, all 2 snoozed."
    assert_line "❌ ERROR: This step fails because Autosana did not start 1 requested test(s) or suite(s)."
}

@test "tests Autosana did not start fail a wait false step whose started tests are all snoozed" {
    export WAIT="false"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":0,"snoozed_flow_count":2,"errors":["Suite Smoke has no tests."]}'
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_all_snoozed.json"

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "✅ 0 ran, all 2 snoozed."
    assert_line "❌ ERROR: This step fails because Autosana did not start 1 requested test(s) or suite(s)."
}

@test "tests Autosana did not start keep the failed-tests message when a started test fails" {
    export MOCK_POLL_RESPONSE_FILE="$PROJECT_ROOT/tests/fixtures/poll_some_failed.json"
    _run_response_with_errors '["Suite Smoke has no tests."]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "   - Suite Smoke has no tests."
    assert_output --partial "did not pass"
    refute_output --partial "This step fails because"
}

@test "a reason that spans lines prints on one line" {
    _run_response_with_errors '["first line\nsecond line\r\n\r\nthird line"]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_line "   - first line second line third line"
    refute_line "second line"
}

@test "a reason that is not a string prints as JSON text" {
    _run_response_with_errors '[{"code": "build_not_found"}, 42, null]'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_output --partial "Autosana did not start 3 requested test(s) or suite(s):"
    assert_line '   - {"code":"build_not_found"}'
    assert_line "   - 42"
    assert_line "   - null"
}

@test "a response without errors passes as before" {
    run bash "$ENTRYPOINT"

    assert_success
    assert_output --partial "All flows passed (2/2)."
    refute_output --partial "did not start"
}

@test "an empty errors array passes as before" {
    _run_response_with_errors '[]'

    run bash "$ENTRYPOINT"

    assert_success
    refute_output --partial "did not start"
}

@test "a null or non-array errors value passes as before" {
    for errors in 'null' '"Suite Smoke has no tests."' '{"reason": "x"}' '3'; do
        _run_response_with_errors "$errors"

        run bash "$ENTRYPOINT"

        assert_success
        refute_output --partial "did not start"
    done
}
