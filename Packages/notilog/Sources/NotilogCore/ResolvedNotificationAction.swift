import Foundation

public enum ResolvedNotificationAction: Equatable {
    case dryRunLog(message: String)
    case shutUpMacDismiss(notificationKey: String)

    public var summary: String {
        switch self {
        case .dryRunLog(let message):
            return message

        case .shutUpMacDismiss(let notificationKey):
            return ([
                "ShutUpMac dismiss:",
                "--dismiss-key",
                notificationKey
            ]).joined(separator: " ")
        }
    }
}
