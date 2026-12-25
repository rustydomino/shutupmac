import Foundation
import NotilogCore

/// Owns the Notilog objects used by the ShutUpMac app.
///
/// This class processes one monitoring cycle at a time. Scheduling and
/// cancellation remain the responsibility of the app-host lifecycle.
nonisolated final class NotilogMonitoringRuntime {
    let runtimePaths: NotilogRuntimePaths

    private let monitoringProcessLock:
        MonitoringProcessLock

    private let scanner: NotificationScanner

    private var store: NotificationStore?
    private var session: ObservationSession
    private var loggingEnabled: Bool

    private var notificationEventLimit: Int
    private var actionRunLimit: Int

    private let automationProcessor:
        NotificationAutomationProcessor

    private let completedVerificationCoordinator:
        CompletedActionVerificationCoordinator

    private let actionResultCoordinator:
        ActionResultCoordinator

    private let eventPersistenceCoordinator:
        NotificationEventPersistenceCoordinator

    private let monitor: NotificationMonitor

    init(
        runtimePaths: NotilogRuntimePaths = .legacyNotilogDefault(),
        initialConfiguration: AutomationConfig? = nil,
        loggingEnabled: Bool = true,
        notificationEventLimit: Int =
            NotificationStore.defaultNotificationEventLimit,
        actionRunLimit: Int =
            NotificationStore.defaultActionRunLimit,
        redactionPolicy: RedactionPolicy = .disabled,
        automationMode: AutomationExecutionMode = .disabled,
        dismissalHandler: NotificationDismissalHandler? = nil,
        dismissalVerificationDelay: TimeInterval = 2.0
    ) throws {
        try runtimePaths.ensureDirectoriesExist()

        let monitoringProcessLock =
            try MonitoringProcessLock(
                lockFileURL: runtimePaths.monitorLock
            )

        let scanner = NotificationScanner()

        let store: NotificationStore?

        let databaseAlreadyExists =
            FileManager.default.fileExists(
                atPath: runtimePaths.database.path
            )

        if loggingEnabled {
            store = try NotificationStore(
                path: runtimePaths.database.path,
                notificationEventLimit:
                    notificationEventLimit,
                actionRunLimit:
                    actionRunLimit
            )
        } else if databaseAlreadyExists {
            store = try NotificationStore(
                path: runtimePaths.database.path,
                accessMode: .readOnly
            )
        } else {
            store = nil
        }

        let previouslyActive =
            try store?.loadActiveNotifications()
                ?? []

        let automationEngine: AutomationEngine

        if let initialConfiguration {
            automationEngine = AutomationEngine(
                rules: try initialConfiguration.notificationRules()
            )
        } else {
            automationEngine = try Self.loadAutomationEngine(
                configURL: runtimePaths.config
            )
        }

        let actionRunner = ActionRunner(
            dismissalHandler: dismissalHandler
        )

        let automationProcessor = NotificationAutomationProcessor(
            engine: automationEngine,
            runner: actionRunner
        )

        let session = ObservationSession()

        let cycleProcessor = MonitoringCycleProcessor(
            previouslyActive: previouslyActive
        )

        // The database may remain open for reading existing history
        // while new persistence is disabled.
        let persistenceStore =
            loggingEnabled ? store : nil

        let completedVerificationCoordinator =
            CompletedActionVerificationCoordinator(
                store: persistenceStore
            )


        let actionResultCoordinator = ActionResultCoordinator(
            store: persistenceStore,
            session: session,
            redactionPolicy: redactionPolicy,
            cycleProcessor: cycleProcessor,
            dismissalVerificationDelay: dismissalVerificationDelay
        )

        let eventPersistenceCoordinator =
            NotificationEventPersistenceCoordinator(
                store: persistenceStore,
                session: session,
                redactionPolicy: redactionPolicy
            )

        let eventCoordinator = NotificationEventCoordinator(
            persistenceCoordinator: eventPersistenceCoordinator,
            automationProcessor: automationProcessor,
            actionResultCoordinator: actionResultCoordinator
        )

        let monitor = NotificationMonitor(
            cycleProcessor: cycleProcessor,
            completedVerificationCoordinator:
                completedVerificationCoordinator,
            eventCoordinator: eventCoordinator,
            automationMode: automationMode
        )

        self.runtimePaths = runtimePaths
        self.monitoringProcessLock =
            monitoringProcessLock
        self.scanner = scanner
        self.store = store
        self.session = session
        self.loggingEnabled = loggingEnabled
        self.notificationEventLimit =
            notificationEventLimit
        self.actionRunLimit = actionRunLimit
        self.automationProcessor =
            automationProcessor
        self.completedVerificationCoordinator =
            completedVerificationCoordinator
        self.actionResultCoordinator =
            actionResultCoordinator
        self.eventPersistenceCoordinator =
            eventPersistenceCoordinator
        self.monitor = monitor

        if loggingEnabled,
        let store {
            try store.startSession(session)
        }

    }

deinit {
    if loggingEnabled,
       let store {
        try? store.endSession(session)
    }
}

    /// Scans the current Notification Center AX tree and processes exactly
    /// one monitoring cycle.
    func processOneCycle(
        at timestamp: Date,
        actionTimestampProvider: () -> Date = { Date() }
    ) throws -> NotificationMonitoringResult {
        let notifications: [VisibleNotification]

        switch scanner.scan() {
        case .success(let scannedNotifications):
            notifications = scannedNotifications

        case .failure(let error):
            throw error
        }

        return try monitor.processScan(
            notifications: notifications,
            at: timestamp,
            actionTimestampProvider: actionTimestampProvider,
            afterCompletedActionVerifications: { _ in },
            beforeAutomation: { _ in },
            beforeActionResultCoordination: { _ in },
            afterRecoveredEvents: { _ in }
        )
    }

    /// Replaces the rules used by subsequent monitoring cycles.
    ///
    /// The caller is responsible for invoking this on the same serial queue
    /// used for processOneCycle().
    func replaceAutomationEngine(
        _ engine: AutomationEngine
    ) {
        automationProcessor.replaceEngine(
            engine
        )
    }

    /// Enables or disables configured notification dismissal actions for
    /// subsequent cycles. Other configured actions are never run by the GUI.
    ///
    /// Monitoring and persistence continue while automation is disabled.
    /// The caller must invoke this on the same serial queue used for
    /// processOneCycle().
    func setRulesAutomationEnabled(
        _ enabled: Bool
    ) {
        monitor.replaceAutomationMode(
            enabled ? .runDismissalsOnly : .disabled
        )
    }


    /// Replaces the redaction policy used by subsequent database writes.
    ///
    /// The caller must invoke this on the same serial queue used for
    /// processOneCycle().
    func replaceRedactionPolicy(
        _ policy: RedactionPolicy
    ) {
        eventPersistenceCoordinator
            .replaceRedactionPolicy(policy)

        actionResultCoordinator
            .replaceRedactionPolicy(policy)
    }

    /// Enables or disables database persistence for subsequent monitoring cycles.
    ///
    /// The database may remain open while logging is disabled so that existing
    /// history can still be read. The caller must invoke this on the same serial
    /// queue used for processOneCycle().
    func setLoggingEnabled(
        _ enabled: Bool
    ) throws {
        guard enabled != loggingEnabled else {
            return
        }

        if enabled {
            let writableStore =
                try NotificationStore(
                    path: runtimePaths.database.path,
                    notificationEventLimit:
                        notificationEventLimit,
                    actionRunLimit:
                        actionRunLimit
                )

            let candidateSession =
                ObservationSession()

            // Do not connect any coordinator until the
            // writable session starts successfully.
            try writableStore.startSession(
                candidateSession
            )

            completedVerificationCoordinator
                .replaceStore(writableStore)

            actionResultCoordinator
                .replacePersistence(
                    store: writableStore,
                    session: candidateSession
                )

            eventPersistenceCoordinator
                .replacePersistence(
                    store: writableStore,
                    session: candidateSession
                )

            store = writableStore
            session = candidateSession
            loggingEnabled = true
        } else {
            guard let currentStore = store else {
                return
            }

            // Open the inspection connection first. If this
            // fails, the active writer remains unchanged.
            let readOnlyStore =
                try NotificationStore(
                    path: runtimePaths.database.path,
                    accessMode: .readOnly
                )

            // If ending the session fails, leave the active
            // persistence configuration unchanged.
            try currentStore.endSession(
                session
            )

            completedVerificationCoordinator
                .replaceStore(nil)

            actionResultCoordinator
                .replacePersistence(
                    store: nil,
                    session: session
                )

            eventPersistenceCoordinator
                .replacePersistence(
                    store: nil,
                    session: session
                )

            // Existing history remains visible, but the
            // retained connection cannot mutate the database.
            store = readOnlyStore
            loggingEnabled = false
        }
    }  

    /// Builds and activates rules from a new configuration.
    ///
    /// The current engine remains active if configuration conversion fails.

    func replaceAutomationConfiguration(
        _ configuration: AutomationConfig
    ) throws {
        try automationProcessor.replaceConfiguration(
            configuration
        )
    }

    /// Loads the most recent persisted notification appearances.
    ///
    /// Results are returned oldest-to-newest so ActivityStore can rebuild
    /// its normal rolling history in chronological order.
    func recentAppearanceEvents(
        limit: Int = 1_000
    ) throws -> [NotificationEventRecord] {
        guard let store else {
            return []
        }

        return try store.recentAppearanceEvents(
            limit: limit
        )
    }

    /// Returns current database statistics when a database is open.
    ///
    /// A database may not exist when logging has always been disabled.
    func databaseStatistics()
        throws -> NotificationStoreStatistics?
    {
        guard let store else {
            return nil
        }

        return try store.statistics()
    }

    /// Updates retention limits and immediately removes excess
    /// historical rows when a database is currently open.
    ///
    /// The caller must invoke this on the same serial queue used for
    /// processOneCycle().
    func updateRetentionLimits(
        notificationEventLimit: Int,
        actionRunLimit: Int
    ) throws {
        if let store {
            try store.updateRetentionLimits(
                notificationEventLimit:
                    notificationEventLimit,
                actionRunLimit:
                    actionRunLimit
            )
        }

        self.notificationEventLimit =
            notificationEventLimit

        self.actionRunLimit =
            actionRunLimit
    }

    /// Replaces the Activity database while preserving the current
    /// scanner, automation configuration, and monitoring-process lock.
    ///
    /// The caller must invoke this on the same serial queue used for
    /// processOneCycle().
    func resetDatabase() throws {
        let shouldResumeLogging = loggingEnabled
        let previousSession = session

        if shouldResumeLogging {
            try store?.endSession(
                previousSession
            )
        }

        replacePersistence(
            store: nil,
            session: previousSession
        )

        // Releasing the final store reference closes SQLite before
        // the database and sidecar files are removed.
        store = nil

        do {
            try removeDatabaseFiles()

            try openReplacementDatabase(
                resumeLogging:
                    shouldResumeLogging
            )
        } catch {
            let resetError = error

            // If removal failed before the old database disappeared,
            // make a best-effort attempt to reopen it so monitoring
            // can continue normally.
            do {
                try openReplacementDatabase(
                    resumeLogging:
                        shouldResumeLogging
                )
            } catch {
                loggingEnabled = false
                store = nil

                replacePersistence(
                    store: nil,
                    session: previousSession
                )
            }

            throw resetError
        }
    }

    private func openReplacementDatabase(
        resumeLogging: Bool
    ) throws {
        let replacementStore =
            try NotificationStore(
                path: runtimePaths.database.path,
                notificationEventLimit:
                    notificationEventLimit,
                actionRunLimit:
                    actionRunLimit
            )

        let replacementSession =
            ObservationSession()

        if resumeLogging {
            try replacementStore.startSession(
                replacementSession
            )
        }

        store = replacementStore
        session = replacementSession
        loggingEnabled = resumeLogging

        replacePersistence(
            store:
                resumeLogging
                    ? replacementStore
                    : nil,
            session: replacementSession
        )
    }

    private func replacePersistence(
        store: NotificationStore?,
        session: ObservationSession
    ) {
        completedVerificationCoordinator
            .replaceStore(store)

        actionResultCoordinator
            .replacePersistence(
                store: store,
                session: session
            )

        eventPersistenceCoordinator
            .replacePersistence(
                store: store,
                session: session
            )
    }

    private func removeDatabaseFiles()
        throws
    {
        let databasePath =
            runtimePaths.database.path

        let databaseFiles = [
            runtimePaths.database,
            URL(
                fileURLWithPath:
                    databasePath + "-wal"
            ),
            URL(
                fileURLWithPath:
                    databasePath + "-shm"
            ),
        ]

        let fileManager =
            FileManager.default

        for fileURL in databaseFiles {
            guard fileManager.fileExists(
                atPath: fileURL.path
            ) else {
                continue
            }

            try fileManager.removeItem(
                at: fileURL
            )
        }
    }

    private static func loadAutomationEngine(
        configURL: URL
    ) throws -> AutomationEngine {
        guard FileManager.default.fileExists(
            atPath: configURL.path
        ) else {
            return AutomationEngine(rules: [])
        }

        let config = try AutomationConfig.load(
            from: configURL
        )

        return AutomationEngine(
            rules: try config.notificationRules()
        )
    }
}
