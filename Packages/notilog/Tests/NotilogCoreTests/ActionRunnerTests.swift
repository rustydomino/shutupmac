import Foundation
@testable import NotilogCore
import XCTest

final class ActionRunnerTests: XCTestCase {
    func testDryRunExpandsDiagnosticLogMessage() {
        let event = sampleEvent()
        let match = AutomationMatch(
            ruleName: "Log notification",
            action: .dryRunLog(
                message: "Notification from {{notification.app}}"
            ),
            event: event
        )

        let result = ActionRunner().runDryRun(match)

        XCTAssertEqual(result.status, .dryRun)
        XCTAssertEqual(result.message, "would log: Notification from Self Service+")
    }

    func testDryRunResolvesDismissActionToNotificationKey() {
        let notificationKey = "AXNotificationCenterAlert|ABC-123"
        let match = AutomationMatch(
            ruleName: "Dismiss notification",
            action: .shutUpMacDismiss,
            event: sampleEvent(key: notificationKey)
        )

        let result = ActionRunner().runDryRun(match)

        XCTAssertEqual(
            result.resolvedAction,
            .shutUpMacDismiss(notificationKey: notificationKey)
        )
        XCTAssertEqual(
            result.message,
            "would run: ShutUpMac dismiss: --dismiss-key \(notificationKey)"
        )
    }

    func testDismissActionUsesInjectedInProcessHandler() {
        let notificationKey = "AXNotificationCenterAlert|ABC-123"
        var receivedNotificationKey: String?
        let match = AutomationMatch(
            ruleName: "Dismiss notification",
            action: .shutUpMacDismiss,
            event: sampleEvent(key: notificationKey)
        )

        let runner = ActionRunner(
            dismissalHandler: { key in
                receivedNotificationKey = key
                return NotificationDismissalResult(
                    succeeded: true,
                    message: "dismissed in process",
                    exitCode: 0
                )
            }
        )

        let result = runner.run(match)

        XCTAssertEqual(receivedNotificationKey, notificationKey)
        XCTAssertEqual(result.status, .succeeded)
        XCTAssertEqual(result.message, "dismissed in process")
        XCTAssertEqual(result.verificationStatus, .probablySucceeded)
    }

    private func sampleEvent(
        key: String = "AXNotificationCenterAlert|test-id"
    ) -> NotificationEvent {
        let notification = VisibleNotification(
            key: key,
            app: "Self Service+",
            title: "Microsoft Teams",
            subtitle: "",
            body: "An update is available."
        )

        return NotificationEvent(
            type: .appeared,
            notification: notification,
            timestamp: Date()
        )
    }
}
