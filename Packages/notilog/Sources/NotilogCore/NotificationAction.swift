import Foundation

public enum NotificationAction {
    public static let shutUpMacHelperPath =
        "/Applications/ShutUpMac.app/Contents/Helpers/shutupmac-cli"

    case dryRunLog(message: String)
    case shutUpMacDismiss

    public var summary: String {
        switch self {
        case .dryRunLog(let message):
            return message

        case .shutUpMacDismiss:
            return "Dismiss notification with ShutUpMac"
        }
    }
}
