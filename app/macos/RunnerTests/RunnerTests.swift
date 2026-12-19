import Cocoa
import FlutterMacOS
import XCTest
import Security
@testable import Stashi_Wallet

class RunnerTests: XCTestCase {

  func testTransportProfileCannotContainTheKeychainRecord() {
    let suite = "StashiPreferenceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MacPreferenceStorage(defaults: defaults) { _ in
      XCTFail("Profile reads should never access Keychain")
      return .missing
    }
    let key = "ui_transport_profile_v1"
    XCTAssertNil(store.read(key: key))
    store.write(key: key, value: "tor_false")
    store.write(key: key, value: "unexpected data")
    XCTAssertEqual(store.read(key: key), "tor_false")
  }

  func testPreferenceMigrationRunsOnceAndKeepsNewSelections() {
    let suite = "StashiPreferenceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var reads = 0
    let store = MacPreferenceStorage(defaults: defaults) { _ in
      reads += 1
      return .value("light")
    }
    XCTAssertEqual(store.read(key: "ui_theme_mode_v1"), "light")
    store.write(key: "ui_theme_mode_v1", value: "dark")
    XCTAssertEqual(store.read(key: "ui_theme_mode_v1"), "dark")
    XCTAssertEqual(reads, 1)
  }

  func testMissingOutboundPreferencesUseAppDefaults() {
    let suite = "StashiPreferenceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MacPreferenceStorage(defaults: defaults) { _ in .missing }
    for key in ["ui_external_api_master_v1", "ui_external_api_komodo_swaps_v1"] {
      XCTAssertNil(store.read(key: key))
      XCTAssertNil(defaults.object(forKey: "stashi.preferences.\(key)"))
      store.write(key: key, value: "false")
      XCTAssertEqual(store.read(key: key), "false")
    }
  }

  func testDeniedLegacyAccessDoesNotEnableRequestsOrPersistAnOptOut() {
    let suite = "StashiPreferenceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var legacyValue: MacPreferenceStorage.LegacyPreference = .unavailable
    var reads = 0
    let store = MacPreferenceStorage(defaults: defaults) { _ in
      reads += 1
      return legacyValue
    }
    let key = "ui_external_api_master_v1"
    XCTAssertEqual(store.read(key: key), "false")
    XCTAssertNil(defaults.object(forKey: "stashi.preferences.\(key)"))
    legacyValue = .value("true")
    XCTAssertEqual(store.read(key: key), "true")
    XCTAssertEqual(store.read(key: key), "true")
    XCTAssertEqual(reads, 2)
    for key in ["pirate_wallet_master_key", "app_passphrase_wrapped_v1", "transport_config_v1"] {
      XCTAssertNil(store.read(key: key))
      store.write(key: key, value: "must-not-persist")
      XCTAssertNil(defaults.string(forKey: "stashi.preferences.\(key)"))
    }
    XCTAssertEqual(reads, 2)
  }

  func testLegacyPreferenceLookupCannotDisplayAuthorizationUI() {
    let query = MacPreferenceStorage.legacyQuery(key: "ui_theme_mode_v1")
    XCTAssertEqual(query[kSecUseAuthenticationUI as String] as? String,
                   kSecUseAuthenticationUIFail as String)
    XCTAssertEqual(query[kSecAttrService as String] as? String,
                   "flutter_secure_storage_service")
  }

  func testCapturePreferenceDefaultsToProtectedAndPersistsExplicitChoice() {
    let suite = "StashiPreferenceTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MacPreferenceStorage(defaults: defaults) { _ in .missing }
    XCTAssertNotEqual(store.read(key: "ui_capture_allowed_v1"), "true")
    store.write(key: "ui_capture_allowed_v1", value: "true")
    XCTAssertEqual(store.read(key: "ui_capture_allowed_v1"), "true")
    store.write(key: "ui_capture_allowed_v1", value: "false")
    XCTAssertEqual(store.read(key: "ui_capture_allowed_v1"), "false")
  }

}
