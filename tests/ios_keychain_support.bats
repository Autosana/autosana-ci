#!/usr/bin/env bats

# iOS keychain access-group remapping preference on confirm-upload.

setup() {
    load 'test_helper/common-setup'
    _common_setup
    export PLATFORM="ios"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.ipa"
}

@test "ios ipa: resigning compatibility preference omitted by default" {
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial '"enable_ios_resigning_compatibility"'
    refute_output --partial '"enable_ios_keychain_access_group_remapping"'
    assert_output --partial "using saved app preference"
}

@test "ios ipa: resigning compatibility enabled via primary input" {
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"enable_ios_resigning_compatibility": true'
    assert_output --partial '"enable_ios_keychain_access_group_remapping": true'
}

@test "ios ipa: resigning compatibility disabled via primary input" {
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="false"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"enable_ios_resigning_compatibility": false'
    assert_output --partial '"enable_ios_keychain_access_group_remapping": false'
}

@test "ios ipa: deprecated remapping alias enabled still works" {
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING="true"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"enable_ios_resigning_compatibility": true'
    assert_output --partial '"enable_ios_keychain_access_group_remapping": true'
}

@test "ios ipa: deprecated remapping alias disabled still works" {
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING="false"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"enable_ios_resigning_compatibility": false'
    assert_output --partial '"enable_ios_keychain_access_group_remapping": false'
}

@test "ios ipa: matching primary and deprecated inputs succeed" {
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING="yes"
    run bash "$ENTRYPOINT"
    assert_success
    assert_output --partial '"enable_ios_resigning_compatibility": true'
    assert_output --partial '"enable_ios_keychain_access_group_remapping": true'
}

@test "ios ipa: conflicting primary and deprecated inputs fail before upload" {
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    export ENABLE_IOS_KEYCHAIN_ACCESS_GROUP_REMAPPING="false"
    run bash "$ENTRYPOINT"
    assert_failure
    assert_output --partial "Conflicting values for enable-ios-resigning-compatibility and enable-ios-keychain-access-group-remapping"
    refute_output --partial '"enable_ios_resigning_compatibility"'
    refute_output --partial '"enable_ios_keychain_access_group_remapping"'
}

@test "ios zip: resigning compatibility preference not sent for simulator builds" {
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.app.zip"
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial '"enable_ios_resigning_compatibility"'
    refute_output --partial '"enable_ios_keychain_access_group_remapping"'
}

@test "android: resigning compatibility preference not sent" {
    export PLATFORM="android"
    export BUILD_PATH="$PROJECT_ROOT/tests/fixtures/dummy.apk"
    export ENABLE_IOS_RESIGNING_COMPATIBILITY="true"
    run bash "$ENTRYPOINT"
    assert_success
    refute_output --partial '"enable_ios_resigning_compatibility"'
    refute_output --partial '"enable_ios_keychain_access_group_remapping"'
}
