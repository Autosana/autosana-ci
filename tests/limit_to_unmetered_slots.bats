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

SLOT_SENTENCE="Your company has no mobile virtual slots. Send limit_to_unmetered_slots false to pay for device time."
STEP_INPUT_LINE="   Set limit-to-unmetered-slots: false on this step to pay for device time."
SLOT_WAIT_LINE="⏳ Waiting for a free unmetered slot."
# Backend app/services/slot_limit.py CHOICE_NOT_STORED_DETAIL and SETTING_UNREAD_DETAIL.
CHOICE_NOT_STORED="Autosana could not store limit_to_unmetered_slots for this run, so nothing ran. Send limit_to_unmetered_slots false to pay for device time."
SETTING_UNREAD="Autosana could not read your company's slot setting, so nothing ran. Try the run again."

_count_lines() {
    grep -cxF -- "$1" <<< "$output" || true
}

_count_matches() {
    grep -cF -- "$1" <<< "$output" || true
}

# Writes one status response per poll: waiting, free (waiting_for null), old (no field), done, or any other waiting_for value.
_poll_sequence() {
    export MOCK_POLL_RESPONSE_SEQUENCE_DIR="$BATS_TEST_TMPDIR/polls"
    export MOCK_POLL_RESPONSE_COUNTER_FILE="$BATS_TEST_TMPDIR/poll-count"
    mkdir -p "$MOCK_POLL_RESPONSE_SEQUENCE_DIR"
    local n=1 group
    for state in "$@"; do
        case "$state" in
            waiting) group='{"name":"Smoke","status":"pending","waiting_for":"unmetered_slot","runs":[{"id":"run-1","name":"Login","url":"u","status":"pending"}]}' ;;
            free) group='{"name":"Smoke","status":"running","waiting_for":null,"runs":[{"id":"run-1","name":"Login","url":"u","status":"running"}]}' ;;
            old) group='{"name":"Smoke","status":"running","runs":[{"id":"run-1","name":"Login","url":"u","status":"running"}]}' ;;
            done) ;;
            *) group='{"name":"Smoke","status":"pending","waiting_for":"'"$state"'","runs":[{"id":"run-1","name":"Login","url":"u","status":"pending"}]}' ;;
        esac
        if [ "$state" = "done" ]; then
            cp "$PROJECT_ROOT/tests/fixtures/poll_all_passed.json" "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/$n.json"
        else
            printf '{"is_complete":false,"run_groups":[%s],"summary":{}}' "$group" > "$MOCK_POLL_RESPONSE_SEQUENCE_DIR/$n.json"
        fi
        n=$((n + 1))
    done
}

@test "a fully refused limited run prints the server's sentence and names the step input" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_STATUS_RUN_FLOWS="403"
    for sentence in "$SLOT_SENTENCE" "Your company has no browser slots."; do
        export MOCK_CURL_BODY_RUN_FLOWS='{"detail":{"detail":"'"$sentence"'","code":"UNMETERED_SLOTS_EXCEEDED","pool":"mobile_virtual","requested":1,"slots":0}}'

        run bash "$ENTRYPOINT"

        assert_failure
        assert_output --partial "❌ ERROR: Failed to trigger flows (HTTP 403)"
        assert_output --partial "$sentence"
        [ "$(_count_lines "$STEP_INPUT_LINE")" -eq 1 ]
    done
}

@test "a partly refused limited run names the step input" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["'"$SLOT_SENTENCE"'"]}'

    run bash "$ENTRYPOINT"

    assert_failure 1
    assert_line "   - $SLOT_SENTENCE"
    [ "$(_count_lines "$STEP_INPUT_LINE")" -eq 1 ]
}

@test "the step input line prints once for several refused runs and never for other errors" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["'"$SLOT_SENTENCE"'","'"$SLOT_SENTENCE"'","Failed to create flow run for suite-1"]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    [ "$(_count_lines "$STEP_INPUT_LINE")" -eq 1 ]

    export MOCK_CURL_BODY_RUN_FLOWS='{"batch_id":"batch-001","flow_run_count":1,"errors":["Failed to create flow run for suite-1"]}'
    run bash "$ENTRYPOINT"
    assert_failure 1
    [ "$(_count_matches "limit-to-unmetered-slots")" -eq 0 ]

    for status_and_body in \
        '403 {"detail":{"detail":"This run needs 3 devices at once.","code":"DEVICE_LIMIT_EXCEEDED"}}' \
        '402 {"detail":"Add credits to run tests."}' \
        '500 <html>bad gateway</html>'; do
        export MOCK_CURL_STATUS_RUN_FLOWS="${status_and_body%% *}"
        export MOCK_CURL_BODY_RUN_FLOWS="${status_and_body#* }"
        run bash "$ENTRYPOINT"
        assert_failure
        [ "$(_count_matches "limit-to-unmetered-slots")" -eq 0 ]
    done
}

@test "a plain-text slot error names the step input once" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_STATUS_RUN_FLOWS="503"
    export MOCK_CURL_BODY_RUN_FLOWS="{\"detail\":\"$CHOICE_NOT_STORED\"}"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "❌ ERROR: Failed to trigger flows (HTTP 503)"
    assert_output --partial "$CHOICE_NOT_STORED"
    [ "$(_count_lines "$STEP_INPUT_LINE")" -eq 1 ]
}

@test "an unread slot setting does not name the step input" {
    export LIMIT_TO_UNMETERED_SLOTS="true"
    export MOCK_CURL_STATUS_RUN_FLOWS="503"
    export MOCK_CURL_BODY_RUN_FLOWS="{\"detail\":\"$SETTING_UNREAD\"}"

    run bash "$ENTRYPOINT"

    assert_failure
    assert_output --partial "$SETTING_UNREAD"
    [ "$(_count_matches "limit-to-unmetered-slots")" -eq 0 ]
}

@test "the poll prints the slot wait once across three waiting polls" {
    _poll_sequence waiting waiting waiting waiting done

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_lines "$SLOT_WAIT_LINE")" -eq 1 ]
}

@test "the poll prints the slot wait again only after a poll without the wait" {
    _poll_sequence waiting waiting free waiting done

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_lines "$SLOT_WAIT_LINE")" -eq 2 ]
}

@test "a status response without waiting_for prints no slot wait" {
    _poll_sequence old old old done

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_matches "Waiting for a free unmetered slot")" -eq 0 ]
}

HOLDS=(
    "usage_charge_failed|⏳ Waiting: Autosana could not charge your company's card for usage. Pay what your company owes in Billing in the Autosana dashboard."
    "renewal_unpaid|⏳ Waiting: your company's plan payment failed. Update your card in Billing in the Autosana dashboard."
    "spending_limit|⏳ Waiting: your company reached its monthly spending limit. Raise the limit in Billing in the Autosana dashboard."
    "workspace_cap|⏳ Waiting: this workspace reached its monthly cap. Raise the cap in Billing in the Autosana dashboard."
    "workspace_device_limit|⏳ Waiting for a device: this workspace is at its limit of devices at once."
)

@test "the poll says once why a company's runs are held" {
    for hold in "${HOLDS[@]}"; do
        rm -rf "$BATS_TEST_TMPDIR/polls" "$BATS_TEST_TMPDIR/poll-count"
        _poll_sequence "${hold%%|*}" "${hold%%|*}" "${hold%%|*}" done

        run bash "$ENTRYPOINT"

        assert_success
        [ "$(_count_lines "${hold#*|}")" -eq 1 ]
    done
}

@test "the poll says when the reason changes" {
    _poll_sequence usage_charge_failed usage_charge_failed waiting waiting done

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_matches "could not charge your company's card")" -eq 1 ]
    [ "$(_count_lines "$SLOT_WAIT_LINE")" -eq 1 ]
}

@test "a reason this version does not know prints nothing" {
    _poll_sequence something_new something_new something_new done

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_matches "⏳ Waiting:")" -eq 0 ]
}

@test "an unknown reason does not hide a known one" {
    _poll_sequence free something_new done
    local poll="$MOCK_POLL_RESPONSE_SEQUENCE_DIR/2.json"
    jq -c '.run_groups += [.run_groups[0] | .waiting_for = "unmetered_slot"]' "$poll" > "$poll.new"
    mv "$poll.new" "$poll"

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_lines "$SLOT_WAIT_LINE")" -eq 1 ]
}

@test "without waiting for results the step still says why the runs are held" {
    export WAIT="false"
    _poll_sequence usage_charge_failed

    run bash "$ENTRYPOINT"

    assert_success
    [ "$(_count_matches "could not charge your company's card")" -eq 1 ]
}
