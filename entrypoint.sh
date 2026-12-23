#!/bin/bash
set -e

# Printed server text must not issue GitHub runner commands. Only the secret token restarts them.
RUNNER_COMMANDS_TOKEN=""
stop_runner_commands() {
  [ "${GITHUB_ACTIONS:-}" = "true" ] || return 0
  RUNNER_COMMANDS_TOKEN="autosana-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  echo "::stop-commands::$RUNNER_COMMANDS_TOKEN"
}
restart_runner_commands() {
  [ -n "$RUNNER_COMMANDS_TOKEN" ] || return 0
  echo "::$RUNNER_COMMANDS_TOKEN::"
  RUNNER_COMMANDS_TOKEN=""
}
# Issue one runner command of the action's own, such as "::warning::...".
runner_command() {
  restart_runner_commands
  echo "$1"
  stop_runner_commands
}
trap restart_runner_commands EXIT
stop_runner_commands

echo "🚀 ========================================"
echo "🚀 Autosana CI Upload Script Starting"
echo "🚀 ========================================"
echo "📅 Timestamp: $(date)"
echo "🔧 Script Version: 3.1"
echo ""

# API Base URL - can be overridden for testing (staging, ngrok, etc.)
# Default: production
API_BASE_URL="${AUTOSANA_API_URL:-https://backend.autosana.ai}"
echo "🌐 API Base URL: $API_BASE_URL"
echo "🎯 Platform: $PLATFORM"
echo "🏷️  Environment: ${ENVIRONMENT:-<default>}"
echo ""

# Redact sensitive fields from payloads before logging
_redact_payload() {
  jq 'if has("variables") then .variables = "[REDACTED]" else . end'
}

# Check common required inputs
if [ -z "$AUTOSANA_KEY" ] || [ -z "$PLATFORM" ]; then
  echo "❌ ERROR: Missing required inputs."
  echo "   - PLATFORM: ${PLATFORM:+SET}${PLATFORM:-NOT SET}"
  exit 1
fi

has_test_selector() {
  [ -n "$SUITE_IDS" ] || [ -n "$FLOW_IDS" ] || [ -n "$LABELS" ] || [ -n "$FOLDER_IDS" ] \
    || [ -n "$SUITE_KEYS" ] || [ -n "$FLOW_KEYS" ] || [ -n "$FOLDER_PATHS" ]
}

# True when a run response refuses runs for lack of unmetered slots or names the API field.
is_slot_refusal() {
  # kcov-ignore-start
  jq -e 'def names_field: tostring | contains("limit_to_unmetered_slots");
    (if (.detail | type) == "object"
      then .detail.code == "UNMETERED_SLOTS_EXCEEDED" or (.detail.detail | names_field)
      else ((.detail // "") | names_field) end)
    or any(.errors[]?; (if type == "object" then .message else . end) | names_field)' >/dev/null 2>&1 <<< "$1"
  # kcov-ignore-end
}
SLOT_REFUSAL_HINT="   Set limit-to-unmetered-slots: false on this step to pay for device time."

KEY_SELECTOR_MODE=false
if [ -n "$FLOW_KEYS" ] || [ -n "$SUITE_KEYS" ] || [ -n "$FOLDER_PATHS" ]; then
  KEY_SELECTOR_MODE=true
  if [ -n "$FLOW_IDS" ] || [ -n "$SUITE_IDS" ] || [ -n "$LABELS" ] || [ -n "$FOLDER_IDS" ]; then
    echo "❌ ERROR: flow-keys, suite-keys and folder-paths cannot be combined with flow-ids, suite-ids, folder-ids or labels."
    exit 1
  fi
fi

# Validate platform and check platform-specific inputs
if [ "$PLATFORM" = "web" ]; then
  echo "🌐 Web platform detected"
  echo "🔍 Checking web-specific environment variables..."
  echo "   APP_ID: $APP_ID"
  echo "   URL: $URL"
  echo "   APP_NAME: ${APP_NAME:-<not set>}"
  echo ""

  if [ -z "$APP_ID" ] || [ -z "$URL" ]; then
    echo "❌ ERROR: Missing required inputs for web platform."
    echo "   Required variables:"
    echo "   - APP_ID: ${APP_ID:+SET}${APP_ID:-NOT SET}"
    echo "   - URL: ${URL:+SET}${URL:-NOT SET}"
    exit 1
  fi

  # Validate app-id format: lowercase alphanumeric with hyphens only
  if ! echo "$APP_ID" | grep -qE '^[a-z0-9]+(-[a-z0-9]+)*$'; then
    echo "❌ ERROR: Invalid app-id format."
    echo "   app-id must be lowercase alphanumeric with hyphens only."
    echo "   Examples: 'my-web-app', 'staging', 'preview-app-123'"
    echo "   Invalid: 'My-App', 'my_app', 'my app'"
    echo "   Provided: '$APP_ID'"
    exit 1
  fi

  # Validate URL format
  if ! echo "$URL" | grep -qE '^https?://'; then
    echo "❌ ERROR: Invalid URL format."
    echo "   URL must start with http:// or https://"
    echo "   Provided: '$URL'"
    exit 1
  fi
elif echo "$PLATFORM" | grep -qE '^(android|ios)$'; then
  echo "📱 Mobile platform detected: $PLATFORM"
  echo "🔍 Checking mobile-specific environment variables..."
  echo "   BUNDLE_ID: $BUNDLE_ID"
  echo "   APP_ID: ${APP_ID:-<not set>}"
  echo "   PLATFORM: $PLATFORM"
  echo "   BUILD_PATH: $BUILD_PATH"
  echo "   APP_NAME: ${APP_NAME:-<not set>}"
  echo ""

  if [ -z "$BUNDLE_ID" ]; then
    echo "❌ ERROR: Missing required inputs for mobile platform."
    echo "   Required variables:"
    echo "   - BUNDLE_ID: ${BUNDLE_ID:+SET}${BUNDLE_ID:-NOT SET}"
    echo "   - PLATFORM: ${PLATFORM:+SET}${PLATFORM:-NOT SET}"
    exit 1
  fi

  # Without a build, the run uses the build Autosana already has for this commit.
  if [ -z "$BUILD_PATH" ] && ! has_test_selector; then
    echo "❌ ERROR: build-path is empty and no tests are selected, so there is nothing to do."
    echo "   Set build-path to upload a build, or set labels, suite-ids, flow-ids, folder-ids,"
    echo "   suite-keys, flow-keys or folder-paths to run tests on the build already uploaded for this commit."
    exit 1
  fi

  # Validate optional app-id format. An app-id equal to the bundle ID means "no
  # custom app-id" to the backend, so bundle ID casing and length are fine there.
  if [ -n "$APP_ID" ] && [ "$APP_ID" != "$BUNDLE_ID" ]; then
    if [ ${#APP_ID} -gt 64 ] || ! echo "$APP_ID" | grep -qE '^[a-z0-9]+([._-][a-z0-9]+)*$'; then
      echo "❌ ERROR: Invalid app-id format."
      echo "   For mobile, app-id must be 64 characters or less, using lowercase letters,"
      echo "   numbers, dots, hyphens, and underscores. It must start and end with a letter"
      echo "   or number, with no two separators in a row."
      echo "   Examples: 'v7.12.0', 'release-7-12', 'canary'"
      echo "   Invalid: 'V7.12.0', 'v7 12', '.v7', 'v7.12.0-', 'v7..1'"
      echo "   Provided: '$APP_ID'"
      exit 1
    fi
  fi
elif [ "$PLATFORM" = "chrome-extension" ]; then
  echo "🧩 Chrome extension platform detected"
  echo "🔍 Checking extension-specific environment variables..."
  echo "   BUNDLE_ID: $BUNDLE_ID"
  echo "   BUILD_PATH: $BUILD_PATH"
  echo "   APP_NAME: ${APP_NAME:-<not set>}"
  echo ""

  # Extension uploads follow the mobile (artifact upload) flow: BUNDLE_ID is
  # the extension's stable identifier (e.g. 'metamask'), BUILD_PATH is a zip
  # of the UNPACKED Manifest V3 extension directory.
  if [ -z "$BUNDLE_ID" ] || [ -z "$BUILD_PATH" ]; then
    echo "❌ ERROR: Missing required inputs for chrome-extension platform."
    echo "   Required variables:"
    echo "   - BUNDLE_ID: ${BUNDLE_ID:+SET}${BUNDLE_ID:-NOT SET} (extension identifier, e.g. 'my-extension')"
    echo "   - BUILD_PATH: ${BUILD_PATH:+SET}${BUILD_PATH:-NOT SET} (zip of the unpacked MV3 extension directory)"
    exit 1
  fi

  if has_test_selector; then
    echo "❌ ERROR: Chrome extension uploads cannot trigger tests directly."
    echo "   Upload and attach the extension, then run tests in a separate 'platform: web' Action step."
    echo "   The web app's default extensions or 'dependencies' input will control the test loadout."
    exit 1
  fi

  case "$(echo "$BUILD_PATH" | tr '[:upper:]' '[:lower:]')" in
    *.zip) : ;;
    *)
      echo "❌ ERROR: chrome-extension builds must be a .zip of the unpacked (MV3) extension directory."
      echo "   Provided: '$BUILD_PATH'"
      exit 1
      ;;
  esac
else
  echo "❌ ERROR: Invalid platform '$PLATFORM'. Must be 'android', 'ios', 'web', or 'chrome-extension'."
  exit 1
fi

echo "✅ All required environment variables are set"
echo ""

# Install jq
echo "📦 Ensuring jq is available..."
echo "   Current directory: $(pwd)"

if command -v jq >/dev/null 2>&1; then
  echo "✅ jq already installed: $(jq --version)"
else
  OS_NAME="$(uname -s)"
  echo "   jq not found. Attempting installation for OS: $OS_NAME"
  if [ "$OS_NAME" = "Darwin" ]; then
    if command -v brew >/dev/null 2>&1; then
      brew install jq
    else
      echo "❌ Homebrew not found on macOS runner; cannot install jq."
      echo "   Please install Homebrew or preinstall jq."
      exit 1
    fi
  elif command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y jq
  elif command -v apk >/dev/null 2>&1; then
    sudo apk add --no-cache jq || apk add --no-cache jq
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y jq
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y jq
  else
    echo "❌ Unsupported environment. Please install jq manually."
    exit 1
  fi

  if command -v jq >/dev/null 2>&1; then
    echo "✅ jq installed successfully: $(jq --version)"
  else
    echo "❌ Failed to install jq"
    exit 1
  fi
fi
echo ""

# Validate the optional per-run web dependency override before any Autosana
# request. Omitted means inherit app defaults; an explicit [] means load none.
DEPENDENCIES_PROVIDED=false
DEPENDENCIES_JSON="null"
if [ -n "${DEPENDENCIES:-}" ]; then
  DEPENDENCIES_PROVIDED=true

  if [ "$PLATFORM" != "web" ]; then
    echo "❌ ERROR: 'dependencies' is supported only for web flow, suite, or label runs."
    exit 1
  fi

  # The backend's explicit suite-key path, which folder paths also take, cannot
  # apply per-run dependency overrides yet. Fail instead of silently running
  # with the app defaults.
  if [ -n "$SUITE_KEYS" ] || [ -n "$FOLDER_PATHS" ]; then
    echo "❌ ERROR: 'dependencies' cannot be combined with suite-keys or folder-paths."
    exit 1
  fi

  if ! has_test_selector; then
    echo "❌ ERROR: 'dependencies' requires a flow, suite, folder, or label selector."
    exit 1
  fi

  # Kcov cannot attribute hits inside multiline command substitutions or quoted
  # programs; behavior is covered by the dependency validation tests.
  # kcov-ignore-start
  if ! jq -e '
    def is_uuid:
      type == "string"
      and test("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$");
    type == "array"
    and all(.[];
      if type == "string" then
        is_uuid
      elif type == "object" then
        ((keys_unsorted - ["app_id", "app_build_id"]) | length == 0)
        and (.app_id | is_uuid)
        and ((has("app_build_id") | not) or (.app_build_id | is_uuid))
      else
        false
      end
    )
  ' >/dev/null 2>&1 <<< "$DEPENDENCIES"; then
  # kcov-ignore-end
    echo "❌ ERROR: 'dependencies' must be a valid JSON array."
    echo "   Each entry must be an app UUID or an object with a UUID app_id and optional UUID app_build_id."
    exit 1
  fi
  DEPENDENCIES_JSON=$(jq -c . <<< "$DEPENDENCIES")
fi

# Run location: an ISO country code. The backend checks it against the platform and device.
LOCATION_CODE=$(printf '%s' "${LOCATION:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:lower:]' '[:upper:]')
if [ -n "$LOCATION_CODE" ] && [ "$PLATFORM" = "chrome-extension" ]; then
  echo "❌ ERROR: 'location' is not supported for Chrome extension uploads."
  echo "   Set it on the 'platform: web' Action step that runs the tests."
  exit 1
fi

# Run language and region: a BCP 47 tag such as de-DE. The backend normalizes and checks it.
LOCALE_CODE=$(printf '%s' "${LOCALE:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
if [ -n "$LOCALE_CODE" ] && [ "$PLATFORM" = "chrome-extension" ]; then
  echo "❌ ERROR: 'locale' is not supported for Chrome extension uploads."
  echo "   Set it on the 'platform: web' Action step that runs the tests."
  exit 1
fi

# Private device: one of the company's own phones, by ID or name. The backend checks ownership and platform.
PRIVATE_DEVICE_JSON="null"
if [ -n "${PRIVATE_DEVICE:-}" ]; then
  if ! echo "$PLATFORM" | grep -qE '^(android|ios)$'; then
    echo "❌ ERROR: 'private-device' is supported only for Android and iOS runs."
    echo "   Remove it from this '$PLATFORM' step."
    exit 1
  fi
  PRIVATE_DEVICE_VALUE=$(printf '%s' "$PRIVATE_DEVICE" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  if [ -z "$PRIVATE_DEVICE_VALUE" ]; then
    echo "❌ ERROR: 'private-device' is blank."
    echo "   Set it to a private device ID or name, or remove it from this step."
    exit 1
  fi
  case "$PRIVATE_DEVICE_VALUE" in
    [Tt][Rr][Uu][Ee]|[Ff][Aa][Ll][Ss][Ee])
      echo "❌ ERROR: private-device takes a device ID or name, not true/false."
      echo "   To run on any real device instead, use physical-device: true."
      exit 1
      ;;
  esac
  if [[ "$PRIVATE_DEVICE_VALUE" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$ || "$PRIVATE_DEVICE_VALUE" =~ ^[0-9A-Fa-f]{40}$ ]]; then
    echo "❌ ERROR: 'private-device' looks like a UDID."
    echo "   A UDID is neither the device's ID nor its name."
    echo "   Use the ID from the device page address, right after /devices/, or the device name."
    exit 1
  fi
  if [[ "$PRIVATE_DEVICE_VALUE" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
    PRIVATE_DEVICE_JSON=$(jq -cn --arg id "$(printf '%s' "$PRIVATE_DEVICE_VALUE" | tr '[:upper:]' '[:lower:]')" '{physical: true, private_device_id: $id}')
  elif [ "$(jq -rn --arg name "$PRIVATE_DEVICE_VALUE" '$name | length')" -gt 100 ]; then
    echo "❌ ERROR: 'private-device' name is longer than 100 characters."
    echo "   Use the device ID, or the device name exactly as the dashboard shows it."
    exit 1
  else
    PRIVATE_DEVICE_JSON=$(jq -cn --arg name "$PRIVATE_DEVICE_VALUE" '{physical: true, private_device_name: $name}')
  fi
  for device_input in "devices:$DEVICES" "device-model:$DEVICE_MODEL" "os-version:$OS_VERSION" "model-match:${MODEL_MATCH:-}" "os-version-match:${OS_VERSION_MATCH:-}"; do
    if [ -n "$(printf '%s' "${device_input#*:}" | tr -d '[:space:]')" ]; then
      echo "❌ ERROR: 'private-device' cannot be combined with '${device_input%%:*}'."
      echo "   A private device is one specific phone. Remove '${device_input%%:*}' from this step."
      if [ "${device_input%%:*}" = "devices" ]; then
        echo "   For a two-device flow, remove 'private-device' instead and name each private device in a devices entry."
      fi
      exit 1
    fi
  done
  if [ -n "$LOCATION_CODE" ]; then
    echo "❌ ERROR: 'private-device' cannot be combined with 'location'."
    echo "   Private devices do not support a run location yet. Remove 'location' from this step."
    exit 1
  fi
  if ! has_test_selector; then
    echo "⚠️  'private-device' applies only when tests are selected; ignoring it because no flow, suite, folder, or label is selected."
  fi
fi

# Device image: an Android emulator or a web browser the workspace saved, by name.
# The backend checks that it exists and is the kind the app runs on.
DEVICE_IMAGE_NAME=$(printf '%s' "${DEVICE_IMAGE:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
if [ -n "${DEVICE_IMAGE:-}" ]; then
  if [ "$PLATFORM" != "android" ] && [ "$PLATFORM" != "web" ]; then
    echo "❌ ERROR: 'device-image' is supported only for Android and web runs."
    echo "   Device images are Android emulators and web browsers. Remove it from this '$PLATFORM' step."
    exit 1
  fi
  if [ -z "$DEVICE_IMAGE_NAME" ]; then
    echo "❌ ERROR: 'device-image' is blank."
    echo "   Set it to a device image name, or remove it from this step."
    exit 1
  fi
  if [ "$(printf '%s' "${PHYSICAL_DEVICE:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" = "true" ]; then
    echo "❌ ERROR: 'device-image' cannot be combined with 'physical-device: true'."
    echo "   A device image is never a real device. Remove 'physical-device' from this step."
    exit 1
  fi
  if [ "$PLATFORM" = "web" ] && [ -n "$WEB_BROWSER" ]; then
    echo "❌ ERROR: 'device-image' cannot be combined with 'web-browser'."
    echo "   A browser image runs in the browser it was saved from. Remove 'web-browser' from this step."
    exit 1
  fi
  for device_input in "private-device:${PRIVATE_DEVICE:-}" "devices:$DEVICES" "device-model:$DEVICE_MODEL" "os-version:$OS_VERSION" "model-match:${MODEL_MATCH:-}" "os-version-match:${OS_VERSION_MATCH:-}"; do
    if [ -n "$(printf '%s' "${device_input#*:}" | tr -d '[:space:]')" ]; then
      echo "❌ ERROR: 'device-image' cannot be combined with '${device_input%%:*}'."
      echo "   A device image already says which device to use. Remove '${device_input%%:*}' from this step."
      exit 1
    fi
  done
  if ! has_test_selector; then
    echo "⚠️  'device-image' applies only when tests are selected; ignoring it because no flow, suite, folder, or label is selected."
  fi
fi

# Of the tests this step starts, at most MAX_CONCURRENCY run concurrently.
MAX_CONCURRENCY_JSON="null"
MAX_CONCURRENCY_VALUE=$(printf '%s' "${MAX_CONCURRENCY:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
if [ -n "$MAX_CONCURRENCY_VALUE" ]; then
  if [[ ! "$MAX_CONCURRENCY_VALUE" =~ ^([1-9][0-9]{0,2}|1000)$ ]]; then
    echo "❌ ERROR: 'max-concurrency' must be a whole number from 1 to 1000."
    echo "   Provided: '$MAX_CONCURRENCY'"
    exit 1
  fi
  MAX_CONCURRENCY_JSON="$MAX_CONCURRENCY_VALUE"
  if ! has_test_selector; then
    echo "⚠️  The action ignores 'max-concurrency' because this step selects no flow, suite, folder, or label."
    echo "   Runs that the upload starts use the limit saved on each automation."
  fi
fi

# Pending runs of a workspace start highest priority first, then oldest first.
PRIORITY_JSON="null"
PRIORITY_VALUE=$(printf '%s' "${PRIORITY:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
if [ -n "$PRIORITY_VALUE" ]; then
  if [[ ! "$PRIORITY_VALUE" =~ ^([1-9][0-9]?|100)$ ]]; then
    echo "❌ ERROR: 'priority' must be a whole number from 1 to 100."
    echo "   Provided: '$PRIORITY'"
    exit 1
  fi
  PRIORITY_JSON="$PRIORITY_VALUE"
  if ! has_test_selector; then
    echo "⚠️  The action ignores 'priority' because this step selects no flow, suite, folder, or label."
    echo "   Runs that the upload starts get the default priority."
  fi
fi

# Autosana puts the result on the commit as a GitHub check with this name.
CHECK_NAME_VALUE=$(printf '%s' "${CHECK_NAME:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
if [ -n "$CHECK_NAME_VALUE" ]; then
  if [[ "$CHECK_NAME_VALUE" == *$'\n'* ]] || [ "${#CHECK_NAME_VALUE}" -gt 255 ]; then
    echo "❌ ERROR: 'check-name' must be one line of text, at most 255 characters."
    exit 1
  fi
  if ! has_test_selector; then
    echo "⚠️  The action ignores 'check-name' because this step selects no flow, suite, folder, or label."
  fi
fi

# true: the tests this step starts use only unmetered slots. false: they may pay for device time.
LIMIT_TO_UNMETERED_SLOTS_JSON="null"
LIMIT_TO_UNMETERED_SLOTS_VALUE=$(printf '%s' "${LIMIT_TO_UNMETERED_SLOTS:-}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]')
if [ -n "$LIMIT_TO_UNMETERED_SLOTS_VALUE" ]; then
  case "$LIMIT_TO_UNMETERED_SLOTS_VALUE" in
    true|false) LIMIT_TO_UNMETERED_SLOTS_JSON="$LIMIT_TO_UNMETERED_SLOTS_VALUE" ;;
    *)
      echo "❌ ERROR: 'limit-to-unmetered-slots' must be true or false."
      echo "   Provided: '$LIMIT_TO_UNMETERED_SLOTS'"
      exit 1
      ;;
  esac
  if ! has_test_selector; then
    echo "⚠️  The action ignores 'limit-to-unmetered-slots' because this step selects no flow, suite, folder, or label."
    echo "   Runs that the upload starts follow your company's setting."
  fi
fi

# A deployment can target a different commit from the trusted workflow checkout.
# Keep checkout-based detection for other events (including intentional custom refs).
PR_HEAD_SHA=$(jq -r '.pull_request.head.sha // empty' "${GITHUB_EVENT_PATH:-}" 2>/dev/null || true)
DEPLOYMENT_SHA=""
case "${GITHUB_EVENT_NAME:-}" in
  deployment|deployment_status)
    DEPLOYMENT_SHA=$(jq -r '.deployment.sha // empty' "${GITHUB_EVENT_PATH:-}" 2>/dev/null || true)
    DEPLOYMENT_SHA="${DEPLOYMENT_SHA:-${GITHUB_SHA:-}}"
    ;;
esac
if [ -n "${INPUT_COMMIT_SHA:-}" ]; then
  COMMIT_SHA="$INPUT_COMMIT_SHA"
  COMMIT_SOURCE="commit-sha input"
elif [ -n "$PR_HEAD_SHA" ]; then
  COMMIT_SHA="$PR_HEAD_SHA"
  COMMIT_SOURCE="pull request payload"
elif [ -n "$DEPLOYMENT_SHA" ]; then
  COMMIT_SHA="$DEPLOYMENT_SHA"
  COMMIT_SOURCE="deployment event"
elif COMMIT_SHA=$(git rev-parse HEAD 2>/dev/null); then
  COMMIT_SOURCE="git checkout"
else
  COMMIT_SHA="${GITHUB_SHA:-}"
  COMMIT_SOURCE="GITHUB_SHA fallback"
fi
# The backend lowercases a full-SHA ref, so uploads must store the same form.
if [[ "$COMMIT_SHA" =~ ^[0-9a-fA-F]{40}$ ]]; then
  COMMIT_SHA=$(printf '%s' "$COMMIT_SHA" | tr 'A-F' 'a-f')
fi
BRANCH_NAME="${INPUT_BRANCH_NAME:-${GITHUB_HEAD_REF:-$GITHUB_REF_NAME}}"
REPO_FULL_NAME="${INPUT_REPO_FULL_NAME:-${GITHUB_REPOSITORY:-}}"

echo "📦 Git Metadata (for PR integration):"
echo "   COMMIT_SHA: ${COMMIT_SHA:-not set} (source: $COMMIT_SOURCE)"
echo "   BRANCH_NAME: ${BRANCH_NAME:-not set}"
echo "   REPO_FULL_NAME: ${REPO_FULL_NAME:-not set}"
echo ""

# Direct test selection is commit-scoped. Upload-only runs retain their existing
# behavior, but a selected run must identify the exact target revision.
if has_test_selector; then
  if [[ ! "$COMMIT_SHA" =~ ^[0-9a-fA-F]{40}$ ]]; then
    echo "❌ ERROR: Direct test runs require a full Git commit SHA."
    echo "   Target commit: ${COMMIT_SHA:-not set}"
    exit 1
  fi
  if [ -z "$REPO_FULL_NAME" ]; then
    echo "❌ ERROR: Direct test runs require GITHUB_REPOSITORY."
    exit 1
  fi
fi

# ============================================================
# WEB PLATFORM FLOW
# ============================================================
if [ "$PLATFORM" = "web" ]; then
  echo "🌐 Starting web URL registration..."
  echo ""

  # kcov-ignore-start
  WEB_PAYLOAD=$(jq -n \
    --arg app_id "$APP_ID" \
    --arg url "$URL" \
    --arg name "$APP_NAME" \
    --arg environment "$ENVIRONMENT" \
    --arg commit_sha "$COMMIT_SHA" \
    --arg branch_name "$BRANCH_NAME" \
    --arg repo_full_name "$REPO_FULL_NAME" \
    --arg variables "$VARIABLES" \
    --arg dependencies_provided "$DEPENDENCIES_PROVIDED" \
    --argjson dependencies "$DEPENDENCIES_JSON" \
    --arg location "$LOCATION_CODE" \
    --arg locale "$LOCALE_CODE" \
    '{app_id: $app_id, url: $url, name: $name, commit_sha: $commit_sha, branch_name: $branch_name, repo_full_name: $repo_full_name}
     + (if $environment != "" then {environment: $environment} else {} end)
     + (if $variables != "" then {variables: $variables} else {} end)
     + (if $dependencies_provided == "true" then {dependencies: $dependencies} else {} end)
     + (if $location != "" then {location: $location} else {} end)
     + (if $locale != "" then {locale: $locale} else {} end)')
  # kcov-ignore-end

  echo "🔄 Registering web build with Autosana..."
  echo "   API Endpoint: $API_BASE_URL/api/ci/upload-web-build"
  echo "   Request Payload:"
  echo "$WEB_PAYLOAD" | _redact_payload | jq '.'
  echo ""

  # kcov-ignore-start
  RESPONSE=$(curl -s -X POST "$API_BASE_URL/api/ci/upload-web-build" \
    --connect-timeout 30 \
    --max-time 60 \
    -H "X-API-Key: $AUTOSANA_KEY" \
    -H "Content-Type: application/json" \
    -d "$WEB_PAYLOAD" \
    -w "\nHTTP Status: %{http_code}\nTotal Time: %{time_total}s\n")
  # kcov-ignore-end

  echo "📡 API Response:"
  echo "$RESPONSE"
  echo ""

  # Extract JSON response
  JSON_RESPONSE=$(echo "$RESPONSE" | head -n 1)
  HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP Status:" | cut -d' ' -f3)

  echo "🔍 Parsed response:"
  echo "   JSON Response: $JSON_RESPONSE"
  echo "   HTTP Status: $HTTP_STATUS"
  echo ""

  # Check HTTP status
  if [ "$HTTP_STATUS" != "200" ]; then
    echo "❌ ERROR: API request failed with HTTP status $HTTP_STATUS"
    echo "   Response body: $JSON_RESPONSE"
    exit 1
  fi

  # Validate JSON
  if ! echo "$JSON_RESPONSE" | jq empty 2>/dev/null; then
    echo "❌ ERROR: API returned invalid JSON"
    echo "   Response body: $JSON_RESPONSE"
    exit 1
  fi

  # Check for error detail
  if echo "$JSON_RESPONSE" | jq -e '.detail' > /dev/null 2>&1; then
    ERROR_DETAIL=$(echo "$JSON_RESPONSE" | jq -r '.detail')
    echo "❌ ERROR: Web URL registration failed"
    echo "   Error detail: $ERROR_DETAIL"
    exit 1
  fi

  REGISTERED_WEB_BUILD_ID=$(echo "$JSON_RESPONSE" | jq -r '.build_id // empty')
  if [ -z "$REGISTERED_WEB_BUILD_ID" ]; then
    runner_command "::warning::Registration did not return build_id; tests will use the app default build."
  else
    echo "Tests pinned to registered web build: $REGISTERED_WEB_BUILD_ID"
  fi

  # Success
  echo "🎉 ========================================"
  echo "🎉 Web URL registered successfully!"
  echo "🎉 ========================================"
  echo "📊 Summary:"
  echo "   App ID: $APP_ID"
  echo "   URL: $URL"
  echo "   Commit SHA: ${COMMIT_SHA:-not set}"
  echo "   Branch: ${BRANCH_NAME:-not set}"
  echo "   Repository: ${REPO_FULL_NAME:-not set}"
  echo "   Completed at: $(date)"
  echo ""
  echo "✅ Registration complete."
fi

# ============================================================
# MOBILE PLATFORM FLOW (android/ios)
# ============================================================
if [ "$PLATFORM" != "web" ] && [ -z "$BUILD_PATH" ]; then
  echo "⏭️  No build-path: skipping the upload. Tests run on the build uploaded for commit $COMMIT_SHA."
  for upload_input in \
    "name:$APP_NAME" \
    "enable-ios-resigning-compatibility:$ENABLE_IOS_RESIGNING_COMPATIBILITY" \
    "enable-ios-keychain-access-group-remapping:$ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING"; do
    if [ -n "${upload_input#*:}" ]; then
      echo "⚠️  '${upload_input%%:*}' applies only to uploads; ignoring it because build-path is empty."
    fi
  done
  echo ""
fi

if [ "$PLATFORM" != "web" ] && [ -n "$BUILD_PATH" ]; then

# Extract filename from build path for API calls
FILENAME=$(basename "$BUILD_PATH")
echo "📁 File Information:"
echo "   Original BUILD_PATH: $BUILD_PATH"
echo "   Extracted FILENAME: $FILENAME"
echo "   File size: $(ls -lh "$BUILD_PATH" 2>/dev/null | awk '{print $5}' || echo 'File not found')"
echo "   File permissions: $(ls -la "$BUILD_PATH" 2>/dev/null | awk '{print $1}' || echo 'File not found')"

parse_optional_bool_input() {
  local raw_value="$1"
  local input_name="$2"
  case "$(echo "$raw_value" | tr '[:upper:]' '[:lower:]')" in
    "") _PARSED_BOOL="" ;;
    true|1|yes) _PARSED_BOOL="true" ;;
    false|0|no) _PARSED_BOOL="false" ;;
    *)
      echo "❌ ERROR: $input_name must be true or false"
      exit 1
      ;;
  esac
}

RESIGNING_COMPATIBILITY_VALUE=""
FILENAME_LOWER=$(echo "$FILENAME" | tr '[:upper:]' '[:lower:]')
# Surface which iOS target this artifact maps to. The backend derives the
# stored extension from the filename: .ipa -> real device, a zipped .app -> simulator.
# A device build must be a .ipa; a re-zipped .ipa (.zip) is treated as a
# simulator build and won't run on real devices.
case "$(echo "$PLATFORM" | tr '[:upper:]' '[:lower:]')" in
  ios*)
    case "$FILENAME_LOWER" in
      *.ipa)
        echo "   iOS build type: real device (.ipa)"
        parse_optional_bool_input "${ENABLE_IOS_RESIGNING_COMPATIBILITY:-}" "enable-ios-resigning-compatibility"
        RESIGNING_COMPATIBILITY_PRIMARY="$_PARSED_BOOL"
        parse_optional_bool_input "${ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING:-}" "enable-ios-keychain-access-group-remapping"
        RESIGNING_COMPATIBILITY_LEGACY="$_PARSED_BOOL"
        if [ -n "$RESIGNING_COMPATIBILITY_PRIMARY" ] && [ -n "$RESIGNING_COMPATIBILITY_LEGACY" ] && [ "$RESIGNING_COMPATIBILITY_PRIMARY" != "$RESIGNING_COMPATIBILITY_LEGACY" ]; then
          echo "❌ ERROR: Conflicting values for enable-ios-resigning-compatibility and enable-ios-keychain-access-group-remapping"
          exit 1
        fi
        RESIGNING_COMPATIBILITY_VALUE="${RESIGNING_COMPATIBILITY_PRIMARY:-$RESIGNING_COMPATIBILITY_LEGACY}"
        ;;
      *)
        echo "   iOS build type: simulator (zipped .app). Upload a .ipa to test on physical devices."
        ;;
    esac
    ;;
esac
echo ""

echo "🎯 Starting upload for $FILENAME (from $BUILD_PATH) to Autosana..."
echo ""

# Step 1: Start Upload
echo "🔄 Step 1: Starting upload process..."
echo "   API Endpoint: $API_BASE_URL/api/ci/start-upload"

# kcov-ignore-start
START_PAYLOAD=$(jq -n \
  --arg bundle_id "$BUNDLE_ID" \
  --arg platform "$PLATFORM" \
  --arg filename "$FILENAME" \
  --arg name "$APP_NAME" \
  --arg environment "$ENVIRONMENT" \
  --arg app_id "$APP_ID" \
  '{bundle_id: $bundle_id, platform: $platform, filename: $filename, name: $name}
   + (if $platform != "chrome-extension" and $environment != "" then {environment: $environment} else {} end)
   + (if $platform != "chrome-extension" and $app_id != "" then {app_id: $app_id} else {} end)')
# kcov-ignore-end

echo "   Request Payload:"
echo "$START_PAYLOAD" | jq '.'
echo ""

# kcov-ignore-start
RESPONSE=$(curl -s -X POST "$API_BASE_URL/api/ci/start-upload" \
  --connect-timeout 30 \
  --max-time 60 \
  -H "X-API-Key: $AUTOSANA_KEY" \
  -H "Content-Type: application/json" \
  -d "$START_PAYLOAD" \
  -w "\nHTTP Status: %{http_code}\nTotal Time: %{time_total}s\n")
# kcov-ignore-end

echo "📡 API Response:"
echo "$RESPONSE"
echo ""

# Extract JSON response (everything before the first newline)
JSON_RESPONSE=$(echo "$RESPONSE" | head -n 1)
HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP Status:" | cut -d' ' -f3)
TOTAL_TIME=$(echo "$RESPONSE" | grep "Total Time:" | cut -d' ' -f3)

echo "🔍 Parsed response:"
echo "   JSON Response: $JSON_RESPONSE"
echo "   HTTP Status: $HTTP_STATUS"
echo "   Total Time: ${TOTAL_TIME}s"
echo ""

# Check HTTP status before parsing JSON
if [ "$HTTP_STATUS" != "200" ]; then
  echo "❌ ERROR: API request failed with HTTP status $HTTP_STATUS"
  echo "   Response body: $JSON_RESPONSE"
  echo "   This may indicate a server error or network issue."
  echo "   Please check the Autosana API status and try again."
  exit 1
fi

# Validate JSON before parsing
if ! echo "$JSON_RESPONSE" | jq empty 2>/dev/null; then
  echo "❌ ERROR: API returned invalid JSON"
  echo "   Response body: $JSON_RESPONSE"
  exit 1
fi

# Display any API warnings
echo "$JSON_RESPONSE" | jq -r '.warnings[]? // empty' 2>/dev/null | while IFS= read -r w; do
  echo "⚠️  $w"
done

UPLOAD_URL=$(echo "$JSON_RESPONSE" | jq -r '.upload_url')
FILE_PATH=$(echo "$JSON_RESPONSE" | jq -r '.file_path')

echo "🔍 Extracted values:"
echo "   UPLOAD_URL: $UPLOAD_URL"
echo "   FILE_PATH: $FILE_PATH"
echo ""

if [ -z "$UPLOAD_URL" ] || [ "$UPLOAD_URL" == "null" ]; then
  echo "❌ ERROR: Failed to retrieve upload URL"
  echo "   Response parsing failed or upload_url is null"
  echo "   Full response was: $RESPONSE"
  exit 1
fi

echo "✅ Upload URL retrieved successfully"
echo ""

# Step 2: Verify build file exists
echo "🔄 Step 2: Verifying build file..."
echo "   Checking file: $BUILD_PATH"
echo "   File exists: $([ -f "$BUILD_PATH" ] && echo 'YES' || echo 'NO')"
echo "   File readable: $([ -r "$BUILD_PATH" ] && echo 'YES' || echo 'NO')"
echo "   File size: $(ls -lh "$BUILD_PATH" 2>/dev/null | awk '{print $5}' || echo 'N/A')"
echo ""

if [ ! -f "$BUILD_PATH" ]; then
  echo "❌ ERROR: Build file not found at: $BUILD_PATH"
  echo "   Current directory: $(pwd)"
  echo "   Directory contents:"
  ls -la "$(dirname "$BUILD_PATH")" 2>/dev/null || echo "   Cannot list directory"
  exit 1
fi

APK_PATH="$BUILD_PATH"
echo "✅ Found build file at: $APK_PATH"
echo "   File details: $(file "$APK_PATH")"
echo ""

# Step 3: Upload
echo "🔄 Step 3: Uploading file..."
echo "   Source: $APK_PATH"
echo "   Destination: $UPLOAD_URL"
echo "   File size: $(ls -lh "$APK_PATH" | awk '{print $5}')"
echo "   Starting upload at: $(date)"
echo ""

UPLOAD_START_TIME=$(date +%s)
# kcov-ignore-start
UPLOAD_RESPONSE=$(curl -s -X PUT "$UPLOAD_URL" \
  --connect-timeout 30 \
  --max-time 600 \
  -H "Content-Type: application/octet-stream" \
  --data-binary @"$APK_PATH" \
  -w "\nHTTP Status: %{http_code}\nTotal Time: %{time_total}s\nUpload Speed: %{speed_upload} bytes/sec\n")
# kcov-ignore-end
UPLOAD_END_TIME=$(date +%s)
UPLOAD_DURATION=$((UPLOAD_END_TIME - UPLOAD_START_TIME))

echo "📤 Upload completed at: $(date)"
echo "   Duration: ${UPLOAD_DURATION} seconds"
echo "   Upload response: $UPLOAD_RESPONSE"
echo ""

# Check upload response for errors
if echo "$UPLOAD_RESPONSE" | grep -q "HTTP Status: [45]"; then
    echo "❌ ERROR: Upload failed with HTTP error"
    echo "   Full response: $UPLOAD_RESPONSE"
    exit 1
fi

echo "✅ File upload completed successfully"
echo ""

# Step 4: Confirm
echo "🔄 Step 4: Confirming upload..."
echo "   API Endpoint: $API_BASE_URL/api/ci/confirm-upload"

if [[ "$FILENAME_LOWER" == *.ipa ]] && echo "$PLATFORM" | tr '[:upper:]' '[:lower:]' | grep -q '^ios'; then
  CONFIRM_MAX_TIME=900
  if [ "$RESIGNING_COMPATIBILITY_VALUE" = "true" ]; then
    echo "   iOS re-signing compatibility: enabled"
  elif [ "$RESIGNING_COMPATIBILITY_VALUE" = "false" ]; then
    echo "   iOS re-signing compatibility: disabled"
  else
    echo "   iOS re-signing compatibility: using saved app preference"
  fi
else
  CONFIRM_MAX_TIME=60
fi

# Build the confirm payload with git metadata for PR integration
# kcov-ignore-start
CONFIRM_PAYLOAD=$(jq -n \
  --arg bundle_id "$BUNDLE_ID" \
  --arg platform "$PLATFORM" \
  --arg file_path "$FILE_PATH" \
  --arg name "$APP_NAME" \
  --arg environment "$ENVIRONMENT" \
  --arg commit_sha "$COMMIT_SHA" \
  --arg branch_name "$BRANCH_NAME" \
  --arg repo_full_name "$REPO_FULL_NAME" \
  --arg variables "$VARIABLES" \
  --arg resigning_compatibility "$RESIGNING_COMPATIBILITY_VALUE" \
  --arg app_id "$APP_ID" \
  --arg location "$LOCATION_CODE" \
  --arg locale "$LOCALE_CODE" \
  '{
    bundle_id: $bundle_id,
    platform: $platform,
    uploaded_file_path: $file_path,
    name: $name,
    commit_sha: $commit_sha,
    branch_name: $branch_name,
    repo_full_name: $repo_full_name
  } + (if $platform != "chrome-extension" and $environment != "" then {environment: $environment} else {} end)
    + (if $platform != "chrome-extension" and $app_id != "" then {app_id: $app_id} else {} end)
    + (if $variables != "" then {variables: $variables} else {} end)
    + (if $resigning_compatibility == "true" then {enable_ios_resigning_compatibility: true, enable_ios_keychain_access_group_remapping: true}
       elif $resigning_compatibility == "false" then {enable_ios_resigning_compatibility: false, enable_ios_keychain_access_group_remapping: false}
       else {} end)
    + (if $location != "" then {location: $location} else {} end)
    + (if $locale != "" then {locale: $locale} else {} end)')
# kcov-ignore-end

echo "   Request Payload:"
echo "$CONFIRM_PAYLOAD" | _redact_payload | jq '.'
echo ""

CONFIRM_START_TIME=$(date +%s)
# kcov-ignore-start
CONFIRM_RESPONSE=$(curl -s -X POST "$API_BASE_URL/api/ci/confirm-upload" \
  --connect-timeout 30 \
  --max-time "$CONFIRM_MAX_TIME" \
  -H "X-API-Key: $AUTOSANA_KEY" \
  -H "Content-Type: application/json" \
  -d "$CONFIRM_PAYLOAD" \
  -w "\nHTTP Status: %{http_code}\nTotal Time: %{time_total}s\n")
# kcov-ignore-end
CONFIRM_END_TIME=$(date +%s)
CONFIRM_DURATION=$((CONFIRM_END_TIME - CONFIRM_START_TIME))

echo "📡 Confirm response received at: $(date)"
echo "   Duration: ${CONFIRM_DURATION} seconds"
echo "   Response: $CONFIRM_RESPONSE"
echo ""

# Extract JSON response for confirmation
CONFIRM_JSON_RESPONSE=$(echo "$CONFIRM_RESPONSE" | head -n 1)
CONFIRM_HTTP_STATUS=$(echo "$CONFIRM_RESPONSE" | grep "HTTP Status:" | cut -d' ' -f3)

echo "🔍 Parsed confirm response:"
echo "   JSON Response: $CONFIRM_JSON_RESPONSE"
echo "   HTTP Status: $CONFIRM_HTTP_STATUS"
echo ""

# Check HTTP status before parsing JSON
if [ "$CONFIRM_HTTP_STATUS" != "200" ]; then
  echo "❌ ERROR: Confirm upload API request failed with HTTP status $CONFIRM_HTTP_STATUS"
  echo "   Response body: $CONFIRM_JSON_RESPONSE"
  echo "   This may indicate a server error or network issue."
  echo "   Please check the Autosana API status and try again."
  exit 1
fi

# Validate JSON before parsing
if ! echo "$CONFIRM_JSON_RESPONSE" | jq empty 2>/dev/null; then
  echo "❌ ERROR: Confirm upload API returned invalid JSON"
  echo "   Response body: $CONFIRM_JSON_RESPONSE"
  exit 1
fi

# Display any API warnings
echo "$CONFIRM_JSON_RESPONSE" | jq -r '.warnings[]? // empty' 2>/dev/null | while IFS= read -r w; do
  echo "⚠️  $w"
done

# Check if confirmation was successful
if echo "$CONFIRM_JSON_RESPONSE" | jq -e '.detail' > /dev/null 2>&1; then
  ERROR_DETAIL=$(echo "$CONFIRM_JSON_RESPONSE" | jq -r '.detail')
  echo "❌ ERROR: Upload confirmation failed"
  echo "   Error detail: $ERROR_DETAIL"
  echo "   Full response: $CONFIRM_RESPONSE"
  echo "   HTTP Status: $CONFIRM_HTTP_STATUS"
  exit 1
fi

# Final success message
echo "🎉 ========================================"
echo "🎉 Upload completed successfully!"
echo "🎉 ========================================"
echo "📊 Summary:"
echo "   Bundle ID: $BUNDLE_ID"
echo "   Platform: $PLATFORM"
echo "   File: $FILENAME"
echo "   File Path: $FILE_PATH"
echo "   Commit SHA: ${COMMIT_SHA:-not set}"
echo "   Branch: ${BRANCH_NAME:-not set}"
echo "   Repository: ${REPO_FULL_NAME:-not set}"
echo "   Total time: $((UPLOAD_DURATION + CONFIRM_DURATION)) seconds"
echo "   Completed at: $(date)"
echo ""

echo "✅ Upload complete."
fi

# ============================================================
# FLOW EXECUTION (optional — runs when an ID, key, or label selector is provided)
# ============================================================

if ! has_test_selector; then
  exit 0
fi

echo ""
echo "🔬 ========================================"
echo "🔬 Running Flows"
echo "🔬 ========================================"
echo ""

# Normalize the wait flag. Default is "true" (block on results and gate the
# job) to preserve the existing contract. "false" means fire-and-forget:
# trigger the flows, print their links, and exit without polling so CI
# isn't held open while tests run on Autosana.
#
# Validate up front (like web-browser above) instead of treating anything
# that isn't exactly "false" as "true". Otherwise a typo or synonym
# (`no`, `0`, `off`, `fals`) silently falls through to the blocking path,
# surprising someone who deliberately asked for no-wait.
WAIT_LOWER=$(echo "${WAIT:-true}" | tr '[:upper:]' '[:lower:]' | tr -d ' ')
case "$WAIT_LOWER" in
  true|false)
    ;;
  *)
    echo "❌ ERROR: Unsupported 'wait' value: '$WAIT'"
    echo "   Allowed: true (default, block on results), false (fire-and-forget)"
    exit 1
    ;;
esac

PHYSICAL_DEVICE_LOWER=$(echo "${PHYSICAL_DEVICE:-false}" | tr '[:upper:]' '[:lower:]' | tr -d ' ')
DEVICE_MODEL_PAYLOAD="$DEVICE_MODEL"
OS_VERSION_PAYLOAD="$OS_VERSION"
DEVICE_MODEL_TRIMMED=$(echo "$DEVICE_MODEL" | tr -d '[:space:]')
OS_VERSION_TRIMMED=$(echo "$OS_VERSION" | tr -d '[:space:]')
DEVICE_MODEL_IS_LATEST="false"
OS_VERSION_IS_LATEST="false"
DEVICES_PROVIDED="false"
DEVICES_JSON="[]"
DEVICE_APP_NEEDS_COMMIT_BUILD="false"
if [ -n "$(echo "$DEVICES" | tr -d '[:space:]')" ]; then
  DEVICES_PROVIDED="true"
  if echo "$PLATFORM" | grep -qE '^(android|ios)$'; then
    if ! DEVICES_JSON=$(echo "$DEVICES" | jq -c . 2>/dev/null); then
      echo "❌ ERROR: devices must be valid JSON."
      exit 1
    fi
    if ! echo "$DEVICES_JSON" | jq -e 'type == "array" and length == 2 and all(.[]; type == "object")' >/dev/null; then
      echo "❌ ERROR: devices must be a JSON array containing exactly two objects."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[];
        ((keys_unsorted - ["physical", "model", "os_version", "match", "private_device_id", "private_device_name", "bundle_id", "app_id", "app_build_id", "platform"]) | length == 0)
        and ((has("physical") | not) or ((.physical | type) == "boolean"))
        and ((has("match") | not) or .match == null or (
          (.match | type) == "object"
          and ((.match | keys_unsorted) - ["model", "os_version"] | length == 0)
          and all(.match[]; . == null or . == "exact" or . == "similar")
        ))
        and ((has("model") | not) or .model == null or ((.model | type) == "string"))
        and ((has("os_version") | not) or .os_version == null or ((.os_version | type) == "string"))
        and ((has("private_device_id") | not) or ((.private_device_id | type) == "string"))
        and ((has("private_device_name") | not) or ((.private_device_name | type) == "string"))
        and ((has("bundle_id") | not) or ((.bundle_id | type) == "string"))
        and ((has("app_id") | not) or ((.app_id | type) == "string"))
        and ((has("app_build_id") | not) or ((.app_build_id | type) == "string"))
        and ((has("platform") | not) or ((.platform | type) == "string"))
      )
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: each device may only contain physical, model, os_version, match, private_device_id, private_device_name, bundle_id, app_id, app_build_id, and platform, with valid values."
      echo "   Set physical to true or false."
      echo "   Set match to {\"model\": ..., \"os_version\": ...}, each \"similar\" or \"exact\", lowercase."
      echo "   Set every other field to a string."
      exit 1
    fi
    # kcov-ignore-start
    DEVICES_JSON=$(echo "$DEVICES_JSON" | jq -c '
      map(
        if has("private_device_id") then .private_device_id |= (gsub("^\\s+|\\s+$"; "") | ascii_downcase) else . end
        | if has("private_device_name") then .private_device_name |= gsub("^\\s+|\\s+$"; "") else . end
        | if has("bundle_id") then .bundle_id |= gsub("^\\s+|\\s+$"; "") else . end
        | if has("app_id") then .app_id |= gsub("^\\s+|\\s+$"; "") else . end
        | if has("app_build_id") then .app_build_id |= (gsub("^\\s+|\\s+$"; "") | ascii_downcase) else . end
        | if has("platform") then .platform |= (gsub("^\\s+|\\s+$"; "") | ascii_downcase) else . end
      )
    ')
    # kcov-ignore-end
    if ! echo "$DEVICES_JSON" | jq -e 'all(.[]; (has("private_device_id") and has("private_device_name")) | not)' >/dev/null; then
      echo "❌ ERROR: a device may set private_device_id or private_device_name, not both."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[] | select(has("private_device_id") or has("private_device_name"));
        .model == null and .os_version == null and .match == null
        and ((has("physical") | not) or .physical == true))
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: a private device cannot set model, os_version, or match, or physical: false."
      echo "   A private device is one specific phone. Remove those fields from that device."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[] | select(has("private_device_id"));
        .private_device_id | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"))
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: private_device_id must be a device ID."
      echo "   Use the ID from the device page address, right after /devices/, or set private_device_name instead."
      exit 1
    fi
    if ! echo "$DEVICES_JSON" | jq -e 'all(.[] | select(has("private_device_name")); .private_device_name | length > 0)' >/dev/null; then
      echo "❌ ERROR: private_device_name is blank."
      echo "   Set it to the device name, or remove it from that device."
      exit 1
    fi
    if ! echo "$DEVICES_JSON" | jq -e 'all(.[] | select(has("private_device_name")); .private_device_name | length <= 100)' >/dev/null; then
      echo "❌ ERROR: private_device_name is longer than 100 characters."
      echo "   Use private_device_id, or the device name exactly as the dashboard shows it."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[] | select(has("private_device_name"));
        .private_device_name | (test("^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}$") or test("^[0-9A-Fa-f]{40}$")) | not)
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: private_device_name looks like a UDID."
      echo "   A UDID is neither the device's ID nor its name."
      echo "   Use the ID from the device page address, right after /devices/, or the device name."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      (.[0].private_device_id == null or .[0].private_device_id != .[1].private_device_id)
      and (.[0].private_device_name == null or .[1].private_device_name == null
        or (.[0].private_device_name | ascii_downcase) != (.[1].private_device_name | ascii_downcase))
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: both devices name the same private device."
      echo "   Choose a different private device for each."
      exit 1
    fi
    if echo "$DEVICES_JSON" | jq -e 'any(.[]; has("private_device_id") or has("private_device_name"))' >/dev/null; then
      if [ -n "$LOCATION_CODE" ]; then
        echo "❌ ERROR: A private device in 'devices' cannot be combined with 'location'."
        echo "   Private devices do not support a run location yet. Remove 'location' from this step."
        exit 1
      fi
    fi
    if ! echo "$DEVICES_JSON" | jq -e 'all(.[]; all(.bundle_id, .app_id; . == null or length > 0))' >/dev/null; then
      echo "❌ ERROR: a device's bundle_id and app_id must not be blank."
      echo "   Remove the blank field from that devices entry, or fill in the value."
      exit 1
    fi
    if ! echo "$DEVICES_JSON" | jq -e 'all(.[] | select(has("platform")); .platform == "ios" or .platform == "android")' >/dev/null; then
      echo "❌ ERROR: a device's platform must be \"ios\" or \"android\" (web apps cannot be mixed with mobile devices)."
      echo "   Set platform to \"ios\" or \"android\", or remove it from that devices entry."
      exit 1
    fi
    # kcov-ignore-start
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[] | select(has("app_build_id"));
        .app_build_id | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"))
    ' >/dev/null; then
    # kcov-ignore-end
      echo "❌ ERROR: app_build_id must be a build ID."
      echo "   Find the build ID with the List App Builds API: GET /api/v1/apps/<app UUID>/builds."
      exit 1
    fi
    if echo "$DEVICES_JSON" | jq -e 'any(.[]; (has("bundle_id") or has("app_id") or has("platform")) and (has("app_build_id") | not))' >/dev/null; then
      DEVICE_APP_NEEDS_COMMIT_BUILD="true"
    fi
    if ! echo "$DEVICES_JSON" | jq -e '
      all(.[];
        ((.model // null) == null or (.model | test("\\S")))
        and ((.os_version // null) == null or (.os_version | test("\\S")))
      )
    ' >/dev/null; then
      echo "❌ ERROR: device model and os_version must be non-empty when provided."
      exit 1
    fi
    if [ "$PHYSICAL_DEVICE_LOWER" = "true" ] || [ -n "$DEVICE_MODEL_TRIMMED" ] || [ -n "$OS_VERSION_TRIMMED" ]; then
      echo "❌ ERROR: devices cannot be combined with physical-device, device-model, or os-version."
      exit 1
    fi
  fi
fi
if [ "$(echo "$DEVICE_MODEL" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" = "latest" ]; then
  DEVICE_MODEL_PAYLOAD=""
  DEVICE_MODEL_IS_LATEST="true"
fi
if [ "$(echo "$OS_VERSION" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" = "latest" ]; then
  OS_VERSION_PAYLOAD=""
  OS_VERSION_IS_LATEST="true"
fi
MODEL_MATCH_LOWER=$(echo "${MODEL_MATCH:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
OS_VERSION_MATCH_LOWER=$(echo "${OS_VERSION_MATCH:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
if echo "$PLATFORM" | grep -qE '^(android|ios)$'; then
  for match_input in "model-match:$MODEL_MATCH_LOWER" "os-version-match:$OS_VERSION_MATCH_LOWER"; do
    case "${match_input#*:}" in
      ""|similar|exact)
        ;;
      *)
        echo "❌ ERROR: Unsupported '${match_input%%:*}' value: '${match_input#*:}'"
        echo "   Allowed: similar (default), exact"
        exit 1
        ;;
    esac
  done
  if [ -n "$MODEL_MATCH_LOWER$OS_VERSION_MATCH_LOWER" ] && [ "$DEVICES_PROVIDED" = "true" ]; then
    echo "❌ ERROR: model-match and os-version-match cannot be combined with devices; set match on each device instead."
    exit 1
  fi
  if [ -n "$MODEL_MATCH_LOWER$OS_VERSION_MATCH_LOWER" ] && [ "$DEVICES_PROVIDED" != "true" ] && [ "$PHYSICAL_DEVICE_LOWER" != "true" ]; then
    echo "❌ ERROR: model-match and os-version-match only apply to real devices; set physical-device: true or remove them."
    exit 1
  fi
  if [ -n "$MODEL_MATCH_LOWER" ] && [ "$DEVICES_PROVIDED" != "true" ] && [ -z "$(echo "$DEVICE_MODEL_PAYLOAD" | tr -d '[:space:]')" ]; then
    echo "❌ ERROR: model-match needs a pinned device-model; set device-model or remove model-match."
    exit 1
  fi
  if [ -n "$OS_VERSION_MATCH_LOWER" ] && [ "$DEVICES_PROVIDED" != "true" ] && [ -z "$(echo "$OS_VERSION_PAYLOAD" | tr -d '[:space:]')" ]; then
    echo "❌ ERROR: os-version-match needs a pinned os-version; set os-version or remove os-version-match."
    exit 1
  fi
  case "$PHYSICAL_DEVICE_LOWER" in
    true|false)
      ;;
    *)
      echo "❌ ERROR: Unsupported 'physical-device' value: '$PHYSICAL_DEVICE'"
      echo "   Allowed: true, false (default)"
      exit 1
      ;;
  esac
  if [ "$DEVICE_MODEL_IS_LATEST" = "true" ]; then
    echo "ℹ️  device-model=latest uses rolling model selection."
  fi
  if [ "$OS_VERSION_IS_LATEST" = "true" ]; then
    echo "ℹ️  os-version=latest uses rolling OS selection."
  fi
elif [ -n "$DEVICE_MODEL" ] || [ -n "$OS_VERSION" ] || [ "$DEVICES_PROVIDED" = "true" ] || [ "$PHYSICAL_DEVICE_LOWER" != "false" ]; then
  echo "⚠️  device selection inputs are mobile-only; ignoring them for platform '$PLATFORM'."
fi

# Convert comma-separated IDs to JSON arrays (strip whitespace)
if [ -n "$FLOW_IDS" ]; then
  FLOW_IDS_JSON=$(echo "$FLOW_IDS" | tr -d ' ' | tr ',' '\n' | sed '/^$/d' | jq -R . | jq -s .)
else
  FLOW_IDS_JSON="[]"
fi

if [ -n "$SUITE_IDS" ]; then
  SUITE_IDS_JSON=$(echo "$SUITE_IDS" | tr -d ' ' | tr ',' '\n' | sed '/^$/d' | jq -R . | jq -s .)
else
  SUITE_IDS_JSON="[]"
fi

# Keys are stable identifiers declared in repo YAML. Preserve internal spaces
# and trim only whitespace around comma-separated values.
if [ -n "$FLOW_KEYS" ]; then
  FLOW_KEYS_JSON=$(echo "$FLOW_KEYS" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d' | jq -R . | jq -s .)
else
  FLOW_KEYS_JSON="[]"
fi

if [ -n "$SUITE_KEYS" ]; then
  SUITE_KEYS_JSON=$(echo "$SUITE_KEYS" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d' | jq -R . | jq -s .)
else
  SUITE_KEYS_JSON="[]"
fi

if [ -n "$FOLDER_IDS" ]; then
  FOLDER_IDS_JSON=$(echo "$FOLDER_IDS" | tr -d ' ' | tr ',' '\n' | sed '/^$/d' | jq -R . | jq -s .)
else
  FOLDER_IDS_JSON="[]"
fi

# Folder names can contain spaces, so trim only around each path, like keys.
if [ -n "$FOLDER_PATHS" ]; then
  FOLDER_PATHS_JSON=$(echo "$FOLDER_PATHS" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d' | jq -R . | jq -s .)
else
  FOLDER_PATHS_JSON="[]"
fi

# Labels resolve server-side to the union of matching suites + flows. We only
# trim surrounding whitespace around each name (not internal spaces) since,
# unlike UUIDs, a label name could legitimately contain spaces.
if [ -n "$LABELS" ]; then
  LABELS_JSON=$(echo "$LABELS" | tr ',' '\n' | sed 's/^ *//;s/ *$//' | sed '/^$/d' | jq -R . | jq -s .)
else
  LABELS_JSON="[]"
fi

# On mobile platforms, WEB_BROWSER is documented as "ignored" (action.yml +
# README) — emit a one-line warning so a mis-wired matrix workflow surfaces
# the drop, but DON'T validate or hard-fail. Validation only matters for
# web; failing a mobile upload because of a typo in a field that mobile
# ignores would break the documented contract.
if [ -n "$WEB_BROWSER" ] && [ "$PLATFORM" != "web" ]; then
  echo "⚠️  'web-browser' is web-only; ignoring '$WEB_BROWSER' for platform '$PLATFORM'."
fi

# Validate WEB_BROWSER client-side for WEB platform only. Without this, a
# typo like "firfox" round-trips to the API and surfaces as a generic 4xx;
# failing locally with a clear message is much faster to act on. Aliases
# (msedge, etc.) are accepted because the backend's normalize_web_browser
# resolves them; we only reject inputs the backend wouldn't recognize.
if [ "$PLATFORM" = "web" ] && [ -n "$WEB_BROWSER" ]; then
  WEB_BROWSER_LOWER=$(echo "$WEB_BROWSER" | tr '[:upper:]' '[:lower:]' | tr -d ' ')
  case "$WEB_BROWSER_LOWER" in
    chrome|chromium|firefox|edge|msedge|webkit)
      ;;
    *)
      echo "❌ ERROR: Unsupported 'web-browser' value: '$WEB_BROWSER'"
      echo "   Allowed: chrome (default), chromium, firefox, edge, webkit"
      echo "   Aliases: msedge -> edge"
      exit 1
      ;;
  esac
fi

# Build the run-flows payload based on platform.
# `web_browser` is only meaningful for web; we omit it for mobile so the
# backend doesn't reject it as an extra field. Empty/unset WEB_BROWSER is
# also omitted, letting the backend default kick in (chrome). A browser image
# sets the browser itself, so a run on one never sends `web_browser`.
if [ "$PLATFORM" = "web" ]; then
  # kcov-ignore-start
  RUN_PAYLOAD=$(jq -n \
    --arg app_id "$APP_ID" \
    --arg app_build_id "${REGISTERED_WEB_BUILD_ID:-}" \
    --arg environment "$ENVIRONMENT" \
    --arg variables "$VARIABLES" \
    --arg web_browser "$WEB_BROWSER" \
    --arg device_image "$DEVICE_IMAGE_NAME" \
    --arg location "$LOCATION_CODE" \
    --arg locale "$LOCALE_CODE" \
    --arg dependencies_provided "$DEPENDENCIES_PROVIDED" \
    --arg key_selector_mode "$KEY_SELECTOR_MODE" \
    --arg repo_full_name "$REPO_FULL_NAME" \
    --arg ref "$COMMIT_SHA" \
    --argjson flow_ids "$FLOW_IDS_JSON" \
    --argjson suite_ids "$SUITE_IDS_JSON" \
    --argjson flow_keys "$FLOW_KEYS_JSON" \
    --argjson suite_keys "$SUITE_KEYS_JSON" \
    --argjson labels "$LABELS_JSON" \
    --argjson folder_ids "$FOLDER_IDS_JSON" \
    --argjson folder_paths "$FOLDER_PATHS_JSON" \
    --argjson dependencies "$DEPENDENCIES_JSON" \
    --argjson max_tests_at_once "$MAX_CONCURRENCY_JSON" \
    --argjson priority "$PRIORITY_JSON" \
    --arg check_name "$CHECK_NAME_VALUE" \
    --argjson limit_to_unmetered_slots "$LIMIT_TO_UNMETERED_SLOTS_JSON" \
    '{app_id: $app_id, repo_full_name: $repo_full_name, ref: $ref}
     + (if $app_build_id != "" then {app_build_id: $app_build_id} else {} end)
     + (if $key_selector_mode == "true"
        then {flow_keys: $flow_keys, suite_keys: $suite_keys}
          + (if $folder_paths != [] then {folder_paths: $folder_paths} else {} end)
        else {flow_ids: $flow_ids, suite_ids: $suite_ids, labels: $labels}
          + (if $folder_ids != [] then {folder_ids: $folder_ids} else {} end) end)
     + (if $environment != "" then {environment: $environment} else {} end)
     + (if $variables != "" then {variables: $variables} else {} end)
     + (if $device_image != ""
        then {device: {image: $device_image}}
        elif $web_browser != ""
        then {web_browser: $web_browser}
        else {} end)
     + (if $dependencies_provided == "true" then {dependencies: $dependencies} else {} end)
     + (if $location != "" then {location: $location} else {} end)
     + (if $locale != "" then {locale: $locale} else {} end)
     + (if $max_tests_at_once != null then {max_tests_at_once: $max_tests_at_once} else {} end)
     + (if $priority != null then {priority: $priority} else {} end)
     + (if $check_name != "" then {check_name: $check_name} else {} end)
     + (if $limit_to_unmetered_slots != null then {limit_to_unmetered_slots: $limit_to_unmetered_slots} else {} end)')
  # kcov-ignore-end
else
  # kcov-ignore-start
  RUN_PAYLOAD=$(jq -n \
    --arg bundle_id "$BUNDLE_ID" \
    --arg app_id "$APP_ID" \
    --arg platform "$PLATFORM" \
    --arg environment "$ENVIRONMENT" \
    --arg variables "$VARIABLES" \
    --arg physical_device "$PHYSICAL_DEVICE_LOWER" \
    --arg device_model "$DEVICE_MODEL_PAYLOAD" \
    --arg os_version "$OS_VERSION_PAYLOAD" \
    --arg model_match "$MODEL_MATCH_LOWER" \
    --arg os_version_match "$OS_VERSION_MATCH_LOWER" \
    --arg devices_provided "$DEVICES_PROVIDED" \
    --argjson private_device "$PRIVATE_DEVICE_JSON" \
    --arg device_image "$DEVICE_IMAGE_NAME" \
    --arg location "$LOCATION_CODE" \
    --arg locale "$LOCALE_CODE" \
    --arg key_selector_mode "$KEY_SELECTOR_MODE" \
    --arg repo_full_name "$REPO_FULL_NAME" \
    --arg ref "$COMMIT_SHA" \
    --argjson devices "$DEVICES_JSON" \
    --argjson flow_ids "$FLOW_IDS_JSON" \
    --argjson suite_ids "$SUITE_IDS_JSON" \
    --argjson flow_keys "$FLOW_KEYS_JSON" \
    --argjson suite_keys "$SUITE_KEYS_JSON" \
    --argjson labels "$LABELS_JSON" \
    --argjson folder_ids "$FOLDER_IDS_JSON" \
    --argjson folder_paths "$FOLDER_PATHS_JSON" \
    --argjson max_tests_at_once "$MAX_CONCURRENCY_JSON" \
    --argjson priority "$PRIORITY_JSON" \
    --arg check_name "$CHECK_NAME_VALUE" \
    --argjson limit_to_unmetered_slots "$LIMIT_TO_UNMETERED_SLOTS_JSON" \
    '{bundle_id: $bundle_id, platform: $platform, repo_full_name: $repo_full_name, ref: $ref}
     + (if $app_id != "" then {app_id: $app_id} else {} end)
     + (if $key_selector_mode == "true"
        then {flow_keys: $flow_keys, suite_keys: $suite_keys}
          + (if $folder_paths != [] then {folder_paths: $folder_paths} else {} end)
        else {flow_ids: $flow_ids, suite_ids: $suite_ids, labels: $labels}
          + (if $folder_ids != [] then {folder_ids: $folder_ids} else {} end) end)
     + (if $environment != "" then {environment: $environment} else {} end)
     + (if $variables != "" then {variables: $variables} else {} end)
     + (if $device_image != ""
        then {device: {image: $device_image}}
        elif $private_device != null
        then {device: $private_device}
        elif $devices_provided == "true"
        then {devices: $devices}
        elif $physical_device == "true" or $device_model != "" or $os_version != ""
        then {device: ({physical: ($physical_device == "true")}
          + (if $device_model != "" then {model: $device_model} else {} end)
          + (if $os_version != "" then {os_version: $os_version} else {} end)
          + (({}
              + (if $model_match != "" then {model: $model_match} else {} end)
              + (if $os_version_match != "" then {os_version: $os_version_match} else {} end))
            | if . == {} then {} else {match: .} end))}
        else {} end)
     + (if $location != "" then {location: $location} else {} end)
     + (if $locale != "" then {locale: $locale} else {} end)
     + (if $max_tests_at_once != null then {max_tests_at_once: $max_tests_at_once} else {} end)
     + (if $priority != null then {priority: $priority} else {} end)
     + (if $check_name != "" then {check_name: $check_name} else {} end)
     + (if $limit_to_unmetered_slots != null then {limit_to_unmetered_slots: $limit_to_unmetered_slots} else {} end)')
  # kcov-ignore-end
fi

echo "🔄 Triggering flows..."
echo "   API Endpoint: $API_BASE_URL/api/v1/flows/run"
echo "   Request Payload:"
# Pipe through _redact_payload so the `variables` field (documented place
# for user-supplied secrets like API tokens) doesn't leak into CI logs.
# Every other payload echo in this script does this — the run-flows echo
# is brand new; matching the existing convention.
echo "$RUN_PAYLOAD" | _redact_payload | jq '.'
echo ""

# Another job may still be uploading a build this run needs at this commit.
# Retry only the 404s the backend tags as build_not_found.
BUILD_WAIT_INTERVAL=15
BUILD_WAIT_ATTEMPTS=40
RUN_HEADERS_FILE=$(mktemp)
attempt=1
while true; do
  # kcov-ignore-start
  RESPONSE=$(curl -s -X POST "$API_BASE_URL/api/v1/flows/run" \
    --connect-timeout 30 \
    --max-time 300 \
    -H "X-API-Key: $AUTOSANA_KEY" \
    -H "Content-Type: application/json" \
    -d "$RUN_PAYLOAD" \
    -D "$RUN_HEADERS_FILE" \
    -w "\nHTTP Status: %{http_code}\n")
  # kcov-ignore-end

  JSON_RESPONSE=$(echo "$RESPONSE" | head -n 1)
  HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP Status:" | cut -d' ' -f3)

  if [ "$PLATFORM" = "web" ] || [ "$HTTP_STATUS" != "404" ] \
    || { [ -n "$BUILD_PATH" ] && [ "$DEVICE_APP_NEEDS_COMMIT_BUILD" != "true" ]; } \
    || ! tr -d '\r' < "$RUN_HEADERS_FILE" | grep -qix 'x-autosana-error: build_not_found'; then
    break
  fi
  if [ "$attempt" -ge "$BUILD_WAIT_ATTEMPTS" ]; then
    BUILD_WAIT_MINUTES=$((BUILD_WAIT_ATTEMPTS * BUILD_WAIT_INTERVAL / 60))
    if [ -n "$BUILD_PATH" ]; then
      echo "❌ ERROR: After $BUILD_WAIT_MINUTES minutes, a devices entry's app still has no build at commit $COMMIT_SHA."
    else
      echo "❌ ERROR: No build for commit $COMMIT_SHA after $BUILD_WAIT_MINUTES minutes."
      echo "   Upload one with build-path in this job or another job of this workflow."
    fi
    if [ "$DEVICE_APP_NEEDS_COMMIT_BUILD" = "true" ]; then
      echo "   A devices entry that names another app needs that app's build at this commit, or an app_build_id."
    fi
    echo "   Response: $JSON_RESPONSE"
    exit 1
  fi
  if [ "$DEVICE_APP_NEEDS_COMMIT_BUILD" = "true" ]; then
    WAIT_REASON=$(echo "$JSON_RESPONSE" | jq -r '.detail | strings | gsub("[\\r\\n]+"; " ")' 2>/dev/null || true)
    printf '⏳ Waiting for a build at commit %s (attempt %s/%s)%s\n' "$COMMIT_SHA" "$attempt" "$BUILD_WAIT_ATTEMPTS" "${WAIT_REASON:+: $WAIT_REASON}"
  else
    echo "⏳ Waiting for the $PLATFORM build of $BUNDLE_ID at commit $COMMIT_SHA (attempt $attempt/$BUILD_WAIT_ATTEMPTS)..."
  fi
  attempt=$((attempt + 1))
  sleep "$BUILD_WAIT_INTERVAL"
done
rm -f "$RUN_HEADERS_FILE"

if [ "$HTTP_STATUS" != "200" ]; then
  echo "❌ ERROR: Failed to trigger flows (HTTP $HTTP_STATUS)"
  echo "   Response: $JSON_RESPONSE"
  if is_slot_refusal "$JSON_RESPONSE"; then
    echo "$SLOT_REFUSAL_HINT"
  fi
  exit 1
fi

if ! echo "$JSON_RESPONSE" | jq empty 2>/dev/null; then
  echo "❌ ERROR: Invalid JSON response from run-flows"
  echo "   Response: $JSON_RESPONSE"
  exit 1
fi

BATCH_ID=$(echo "$JSON_RESPONSE" | jq -r '.batch_id')
FLOW_RUN_COUNT=$(echo "$JSON_RESPONSE" | jq -r '.flow_run_count')
SNOOZED_FLOW_COUNT=$(echo "$JSON_RESPONSE" | jq -r '.snoozed_flow_count // 0')

if [ -z "$BATCH_ID" ] || [ "$BATCH_ID" = "null" ]; then
  echo "❌ ERROR: Failed to retrieve batch ID from response"
  echo "   Response: $JSON_RESPONSE"
  exit 1
fi

if [ "$SNOOZED_FLOW_COUNT" != "0" ]; then
  echo "✅ Triggered $FLOW_RUN_COUNT flow(s) ($SNOOZED_FLOW_COUNT snoozed)"
else
  echo "✅ Triggered $FLOW_RUN_COUNT flow(s)"
fi
echo "   Batch ID: $BATCH_ID"
CHECK_URL=$(echo "$JSON_RESPONSE" | jq -r '.check.url // empty')
if [ -n "$CHECK_URL" ]; then
  echo "   GitHub check: $CHECK_URL"
elif [ -n "$CHECK_NAME_VALUE" ]; then
  echo "⚠️  Autosana did not create the GitHub check '$CHECK_NAME_VALUE', so the result will not show on the commit."
fi

# A 200 can still carry reasons why some requested tests did not start.
NOT_STARTED_COUNT=$(echo "$JSON_RESPONSE" | jq '.errors | if type == "array" then length else 0 end')
if [ "$NOT_STARTED_COUNT" -gt 0 ]; then
  echo "❌ ERROR: Autosana did not start $NOT_STARTED_COUNT requested test(s) or suite(s):"
  # kcov-ignore-start
  echo "$JSON_RESPONSE" | jq -r '
    .errors[]
    | (if type == "string" then . elif type == "object" and (.message | type) == "string" then .message else tojson end)
    | gsub("[\\r\\n]+"; " ")
    | gsub("##\\["; "# #[")
    | "   - " + .
  '
  # kcov-ignore-end
  if is_slot_refusal "$JSON_RESPONSE"; then
    echo "$SLOT_REFUSAL_HINT"
  fi
fi
echo ""

# Exits 0, or 1 when Autosana did not start a requested test.
exit_ok_unless_tests_not_started() {
  if [ "$NOT_STARTED_COUNT" -gt 0 ]; then
    echo "❌ ERROR: This step fails because Autosana did not start $NOT_STARTED_COUNT requested test(s) or suite(s)."
    exit 1
  fi
  exit 0
}

# Publish before polling so failed or interrupted tests still expose their batch.
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'batch-id=%s\n' "$BATCH_ID" >> "$GITHUB_OUTPUT"
fi

# Polling configuration
POLL_INTERVAL=15
PRINTED_IDS_FILE=$(mktemp)
trap 'rm -f "$PRINTED_IDS_FILE"; restart_runner_commands' EXIT

# Initial poll to show all flow links upfront
sleep 2
# kcov-ignore-start
INIT_RESPONSE=$(curl -s -X GET "$API_BASE_URL/api/v1/runs/status?batch_id=$BATCH_ID" \
  --connect-timeout 30 \
  --max-time 30 \
  -H "X-API-Key: $AUTOSANA_KEY" || true)
# kcov-ignore-end

LINKS_PRINTED=false
if echo "$INIT_RESPONSE" | jq empty 2>/dev/null; then
  echo "📋 Flows:"
  echo "$INIT_RESPONSE" | jq -c '.run_groups[]' 2>/dev/null | while IFS= read -r group; do
    GROUP_NAME=$(echo "$group" | jq -r '.name')
    echo ""
    echo "  $GROUP_NAME"
    echo "group:$GROUP_NAME" >> "$PRINTED_IDS_FILE"
    echo "$group" | jq -c '.runs[]' 2>/dev/null | while IFS= read -r flow; do
      FLOW_NAME=$(echo "$flow" | jq -r '.name')
      FLOW_URL=$(echo "$flow" | jq -r '.url')
      printf "    · %-40s %s\n" "$FLOW_NAME" "$FLOW_URL"
    done
  done
  echo ""
  LINKS_PRINTED=true
fi

# Fire-and-forget: flows are triggered and running on Autosana. Don't block
# the CI job on results.
if [ "$WAIT_LOWER" = "false" ]; then
  echo "🏃 Not waiting for results (wait: false)."
  # Results are not known yet: report "triggered" and leave the rest empty.
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf 'status=triggered\npassed-count=\nfailed-count=\nskipped-count=\ntotal-count=\nresults-path=\n' >> "$GITHUB_OUTPUT"
  fi
  if [ "$FLOW_RUN_COUNT" = "0" ] && [ "$SNOOZED_FLOW_COUNT" != "0" ]; then
    echo "✅ 0 ran, all $SNOOZED_FLOW_COUNT snoozed."
    exit_ok_unless_tests_not_started
  fi
  # Only point at "the links above" when we actually printed them. The
  # initial status GET is best-effort (it can fail on a transient blip),
  # and the blocking path tolerates that by retrying in the poll loop — but
  # no-wait has no such retry, so don't promise links we didn't print.
  if [ "$LINKS_PRINTED" = "true" ]; then
    echo "   $FLOW_RUN_COUNT flow(s) are running on Autosana — track them at the links above or in the dashboard."
  else
    echo "   $FLOW_RUN_COUNT flow(s) are running on Autosana — track them in the dashboard (batch $BATCH_ID)."
  fi
  if [ -n "$CHECK_URL" ]; then
    echo "   The GitHub check '$CHECK_NAME_VALUE' on commit $COMMIT_SHA shows the result when they finish."
  fi
  exit_ok_unless_tests_not_started
fi

echo "⏳ Waiting for results..."
echo ""

SLOT_WAIT_SHOWN=false
while true; do
  # kcov-ignore-start
  STATUS_RESPONSE=$(curl -s -X GET "$API_BASE_URL/api/v1/runs/status?batch_id=$BATCH_ID" \
    --connect-timeout 30 \
    --max-time 30 \
    -H "X-API-Key: $AUTOSANA_KEY" || true)
  # kcov-ignore-end

  if ! echo "$STATUS_RESPONSE" | jq empty 2>/dev/null; then
    echo "   ⚠ Warning: Invalid response from status API, retrying..."
    sleep "$POLL_INTERVAL"
    continue
  fi

  # Print newly completed flows grouped by suite (streaming output)
  echo "$STATUS_RESPONSE" | jq -c '.run_groups[]' 2>/dev/null | while IFS= read -r group; do
    GROUP_NAME=$(echo "$group" | jq -r '.name')

    echo "$group" | jq -c '(.runs // [])[], ((.snoozed_runs // [])[] | .status = "snoozed")' 2>/dev/null | while IFS= read -r flow; do
      FLOW_STATUS=$(echo "$flow" | jq -r '.status')
      FLOW_ID=$(echo "$flow" | jq -r '.id')

      case "$FLOW_STATUS" in
        passed|failed|error|terminated|skipped|snoozed) : ;;
        *) continue ;;
      esac

      if grep -Fxq "$FLOW_ID" "$PRINTED_IDS_FILE" 2>/dev/null; then
        continue
      fi

      # Print group header on first flow from this group
      if ! grep -Fxq "group:$GROUP_NAME" "$PRINTED_IDS_FILE" 2>/dev/null; then
        echo "group:$GROUP_NAME" >> "$PRINTED_IDS_FILE"
        echo ""
        echo "  $GROUP_NAME"
      fi

      echo "$FLOW_ID" >> "$PRINTED_IDS_FILE"

      FLOW_NAME=$(echo "$flow" | jq -r '.name')
      FLOW_URL=$(echo "$flow" | jq -r '.url')

      case "$FLOW_STATUS" in
        passed)     printf "    ✓ %-40s PASSED   %s\n" "$FLOW_NAME" "$FLOW_URL" ;;
        failed)     printf "    ✗ %-40s FAILED   %s\n" "$FLOW_NAME" "$FLOW_URL" ;;
        error)      printf "    ⚠ %-40s ERROR    %s\n" "$FLOW_NAME" "$FLOW_URL" ;;
        terminated) printf "    ■ %-40s TERMINATED\n" "$FLOW_NAME" ;;
        skipped)    printf "    → %-40s SKIPPED\n" "$FLOW_NAME" ;;
        snoozed)    printf "    ☾ %-40s SNOOZED\n" "$FLOW_NAME" ;;
      esac

      REVIEW_SUMMARY=$(echo "$flow" | jq -r '.summary // empty')
      if [ -n "$REVIEW_SUMMARY" ]; then
        echo "      $REVIEW_SUMMARY"
      elif [ "$FLOW_STATUS" = "skipped" ]; then
        # Why the run never started, such as a full device limit or too few unmetered slots.
        SKIP_REASON=$(echo "$flow" | jq -r '(.error_message | if type == "string" then . else "" end) | gsub("\r"; "\n") | split("\n")[0] // ""')
        [ -z "$SKIP_REASON" ] || echo "      $SKIP_REASON"
      fi
    done
  done

  # Say so when runs start waiting for a slot, and again only after a poll without the wait.
  if echo "$STATUS_RESPONSE" | jq -e 'any(.run_groups[]?; .waiting_for? == "unmetered_slot")' >/dev/null 2>&1; then
    [ "$SLOT_WAIT_SHOWN" = "true" ] || echo "⏳ Waiting for a free unmetered slot."
    SLOT_WAIT_SHOWN=true
  else
    SLOT_WAIT_SHOWN=false
  fi

  IS_COMPLETE=$(echo "$STATUS_RESPONSE" | jq -r '.is_complete')
  if [ "$IS_COMPLETE" = "true" ]; then
    break
  fi

  sleep "$POLL_INTERVAL"
done

# Final summary
echo ""
echo "========================================"
echo "  Results Summary"
echo "========================================"

TOTAL_GROUPS=$(echo "$STATUS_RESPONSE" | jq -r '.summary.total_groups // 0')
PASSED_GROUPS=$(echo "$STATUS_RESPONSE" | jq -r '.summary.passed_groups // 0')

TOTAL=$(echo "$STATUS_RESPONSE" | jq -r '.summary.total_flows // 0')
PASSED=$(echo "$STATUS_RESPONSE" | jq -r '.summary.passed_flows // 0')
FAILED=$(echo "$STATUS_RESPONSE" | jq -r '.summary.failed_flows // 0')
ERROR_COUNT=$(echo "$STATUS_RESPONSE" | jq -r '.summary.error_flows // 0')
TERMINATED=$(echo "$STATUS_RESPONSE" | jq -r '.summary.terminated_flows // 0')
SKIPPED=$(echo "$STATUS_RESPONSE" | jq -r '.summary.skipped_flows // 0')
SNOOZED=$(echo "$STATUS_RESPONSE" | jq -r '.summary.snoozed_flows // 0')

# Save the final status response for later steps. It is never printed: it can
# hold flow summaries written by the test agent.
RESULTS_PATH="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/autosana-results-${BATCH_ID//[^A-Za-z0-9_-]/_}.json"
if ! printf '%s\n' "$STATUS_RESPONSE" > "$RESULTS_PATH" 2>/dev/null; then
  RESULTS_PATH=""
fi

# Publish the outcome on exit so every branch below is covered without
# changing its exit code. $1 is the exit code of this script.
# shellcheck disable=SC2317  # only called from the EXIT trap below
_publish_outputs() {
  local exit_code="$1" result_status="passed"
  [ -n "${GITHUB_OUTPUT:-}" ] || return 0
  if [ "$exit_code" -ne 0 ]; then
    if [ "$ERROR_COUNT" -gt 0 ] && [ "$FAILED" -eq 0 ]; then
      result_status="error"
    else
      result_status="failed"
    fi
  fi
  printf 'status=%s\npassed-count=%s\nfailed-count=%s\nskipped-count=%s\ntotal-count=%s\nresults-path=%s\n' \
    "$result_status" "$PASSED" "$FAILED" "$SKIPPED" "$TOTAL" "$RESULTS_PATH" >> "$GITHUB_OUTPUT" || true
}
trap '_publish_outputs "$?"; rm -f "$PRINTED_IDS_FILE"' EXIT

echo "   Suites:  $PASSED_GROUPS/$TOTAL_GROUPS passed"
echo "   Flows:   $PASSED/$TOTAL passed"
[ "$FAILED" != "0" ] && echo "   Failed:  $FAILED"
[ "$ERROR_COUNT" != "0" ] && echo "   Error:   $ERROR_COUNT"
[ "$TERMINATED" != "0" ] && echo "   Terminated: $TERMINATED"
[ "$SKIPPED" != "0" ] && echo "   Skipped: $SKIPPED"
[ "$SNOOZED" != "0" ] && echo "   Snoozed: $SNOOZED"
echo ""

# API totals exclude skips and already fold passing retries into passed_flows.
# A remaining skip means the requested flow never passed (for example, setup
# failed). Cleanup errors alone must not fail otherwise successful flows.
if [ "$FAILED" -gt 0 ] || [ "$ERROR_COUNT" -gt 0 ] || [ "$TERMINATED" -gt 0 ]; then
  echo "❌ $((FAILED + ERROR_COUNT + TERMINATED)) flow(s) did not pass (failed: $FAILED, error: $ERROR_COUNT, terminated: $TERMINATED)."
  exit 1
fi
if [ "$SKIPPED" -gt 0 ]; then
  echo "❌ $SKIPPED flow(s) were skipped without a passing retry. Check setup and execution results."
  exit 1
fi

# Check each suite as well: an empty failed setup must not be hidden by another
# suite's passing flows. An errored suite whose flows all passed may have only
# failed cleanup, which is allowed. A cancelled suite remains a failure.
BAD_GROUPS=$(echo "$STATUS_RESPONSE" | jq '[.run_groups[]? | select(
  .status == "terminated" or
  ((.status != "passed") and ((.runs | length) == 0)) or
  any(.runs[]?; .status != "passed")
)] | length')
if [ "$BAD_GROUPS" -gt 0 ]; then
  echo "❌ Suite execution did not complete all requested flows successfully. Check setup and execution results."
  exit 1
fi

SNOOZED_NOTE=""
[ "$SNOOZED" -gt 0 ] && SNOOZED_NOTE=" ($SNOOZED snoozed)"
if [ "$TOTAL" -gt 0 ] && [ "$PASSED" -eq "$TOTAL" ]; then
  echo "✅ All flows passed ($PASSED/$TOTAL)$SNOOZED_NOTE."
  exit_ok_unless_tests_not_started
elif [ "$TOTAL" -eq 0 ] && [ "$PASSED" -eq 0 ] && [ "$SNOOZED" -gt 0 ]; then
  echo "✅ 0 ran, all $SNOOZED snoozed."
  exit_ok_unless_tests_not_started
elif [ "$TOTAL" -eq 0 ] && [ "$PASSED" -eq 0 ]; then
  echo "❌ No flows ran (TOTAL=$TOTAL). Refusing to report success."
else
  echo "❌ Inconsistent run summary: passed=$PASSED, skipped=$SKIPPED, total=$TOTAL (failed: $FAILED, error: $ERROR_COUNT, terminated: $TERMINATED)."
fi
exit 1
