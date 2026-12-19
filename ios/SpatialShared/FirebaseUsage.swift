import Foundation
import FirebaseCore
import FirebaseAnalytics

/// Only the foreground application installs this adapter. Never initialise Firebase
/// in a stdio runner, in tests, or merely because the app was installed.
@MainActor
enum FirebaseUsage {
    private static var started = false

    static func connect() {
        #if HOT_STORE && !DEBUG && !targetEnvironment(simulator)
        guard !CommandLine.arguments.contains("--mcp-stdio"),
              let productionID = Bundle.main.object(forInfoDictionaryKey: "HOTProductionBundleID") as? String,
              !productionID.isEmpty, Bundle.main.bundleIdentifier == productionID,
              let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
              let options = FirebaseOptions(contentsOfFile: path),
              options.bundleID == Bundle.main.bundleIdentifier else { return }

        // The engine verifies the App Store environment and a current opt-in
        // before it can invoke the sink, including when it drains an MCP queue.
        UsageAnalytics.setSink({ event, parameters in
            guard UsageAnalytics.isEnabled else { return }
            if !started {
                if FirebaseApp.app() == nil { FirebaseApp.configure(options: options) }
                Analytics.setConsent([.analyticsStorage: .granted, .adStorage: .denied,
                                      .adUserData: .denied, .adPersonalization: .denied])
                Analytics.setAnalyticsCollectionEnabled(true)
                started = true
            }
            Analytics.logEvent(event.rawValue, parameters: parameters)
        }, revoke: {
            guard FirebaseApp.app() != nil else { return }
            Analytics.setAnalyticsCollectionEnabled(false)
            Analytics.setConsent([.analyticsStorage: .denied, .adStorage: .denied,
                                  .adUserData: .denied, .adPersonalization: .denied])
            Analytics.resetAnalyticsData()
            started = false
        })
        #endif
    }
}
