import Flutter
import UIKit
import XCTest
@testable import Runner

class RunnerTests: XCTestCase {

  func testInactiveWalletAlwaysRemainsCovered() {
    for protectionEnabled in [false, true] {
      for captured in [false, true] {
        XCTAssertTrue(AppDelegate.shouldShowScreenShield(
          isActive: false,
          captureProtectionEnabled: protectionEnabled,
          isCaptured: captured
        ))
      }
    }
  }

  func testActiveRecordingIsCoveredWhenProtectionIsEnabled() {
    XCTAssertTrue(AppDelegate.shouldShowScreenShield(
      isActive: true,
      captureProtectionEnabled: true,
      isCaptured: true
    ))
  }

  func testActiveRecordingIsVisibleWhenUserAllowsCapture() {
    XCTAssertFalse(AppDelegate.shouldShowScreenShield(
      isActive: true,
      captureProtectionEnabled: false,
      isCaptured: true
    ))
  }

  func testActiveUncapturedWalletRemainsVisible() {
    for protectionEnabled in [false, true] {
      XCTAssertFalse(AppDelegate.shouldShowScreenShield(
        isActive: true,
        captureProtectionEnabled: protectionEnabled,
        isCaptured: false
      ))
    }
  }

}
