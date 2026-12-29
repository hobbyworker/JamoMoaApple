import DataLayer
import Domain
import Foundation
import Presentation

/// The single place where concrete implementations are wired into the
/// abstractions they satisfy — the one file of the app that imports Domain and
/// DataLayer. Everything else sees Presentation alone, and gets what it needs
/// from the ``AppContainer`` built here.
@MainActor
enum CompositionRoot {
    static func makeContainer() -> AppContainer {
        AppContainer(composedHere: ())
    }

    /// The folder of Application Support the app keeps files of its own in, by name.
    fileprivate static let supportFolder = "JamoMoa"

    /// The app's facts, read once from the bundle — its Info.plist and the build settings that fill it. The app-hosted
    /// tests read the same facts to know what the menus should say.
    static func appInfo(of bundle: Bundle) -> AppInfo {
        let processName = ProcessInfo.processInfo.processName
        return AppInfo(
            displayName: bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? processName,
            // The Info.plist value itself, never a per-language override: a suggested file is named the same whatever
            // the UI language.
            fileStem: bundle.infoDictionary?["CFBundleName"] as? String ?? processName,
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            // Not a per-language override either, so it reads the same in every language.
            copyright: bundle.infoDictionary?["NSHumanReadableCopyright"] as? String ?? "",
            bundleIdentifier: bundle.bundleIdentifier ?? "",
            site: bundle.object(forInfoDictionaryKey: "BrandSiteURL") as? String ?? "",
            // The localization the app runs in — the in-app language override included, like the rest of the UI.
            localization: bundle.preferredLocalizations.first)
    }
}

/// Everything the app runs on, built once by ``CompositionRoot`` and handed to the scenes, the app delegate and the
/// entry points — nothing reaches for it from anywhere else.
struct AppContainer {
    /// The app's facts — name, version, site — read once.
    let appInfo: AppInfo
    let contentViewModel: ContentViewModel
    let compression: FileCompression
    let watchedFolders: WatchedFolderCoordinator
    /// Each feature window's quick-options bar and row actions.
    let quickOptions: QuickOptionsSelection
    let watchedQuickOptions: QuickOptionsSelection
    let rowActions: RowActionSelection
    let watchedRowActions: RowActionSelection
    let appSettings: AppSettingsViewModel
    let notifications: ResultNotifications
    /// The system's banners — `nil` in a launch the tests started, which asks the system for nothing.
    let banners: NotificationBanners?
    /// The metadata columns' source, shared by both windows' tables.
    let fileDetails: FileDetails
    /// The one popup a truncated label in either window's table expands into.
    let expansionPopup: ExpansionPopupPanel
    /// For the Shortcuts file actions.
    let fileConversion: FileConversion
    let serviceProvider: ServiceProvider
    /// The global shortcuts, and the windows they ask the status item to open.
    let summonShortcuts: SummonShortcutsViewModel
    let windowRequests: WindowRequests
    /// Which windows were open at the last quit.
    let windowRestoration: WindowRestoration
    /// Where the screens keep their own view state (`@AppStorage`) — the defaults the app keeps its settings in.
    let appStorage: UserDefaults
    let extraPanes: ExtraPanes
    /// What the build adds to the menus, the quick-options bars, Settings ▸ General and Settings ▸ About from outside
    /// the repository — nil in this repository's own build.
    let extraFeature: (any ExtraFeature)?
    /// The developer log — it keeps lines only while developer mode is on.
    let developerLog: DeveloperLog
    /// What is being done with files, for a quit to end.
    let fileWork: FileWork
}

extension AppContainer {
    /// Built only by ``CompositionRoot``.
    fileprivate init(composedHere: Void) {
        let appInfo = CompositionRoot.appInfo(of: Bundle.main)
        // A launch the tests started keeps nothing in the app's own settings, log folder or login item, and starts with
        // no watched folders — it is the user's app by identity, and would write over what the user set.
        let testRun = TestRunStorage.name(environment: ProcessInfo.processInfo.environment,
                                          appIdentifier: appInfo.bundleIdentifier)
        let settings = testRun.map(TestRunStorage.emptiedSettings)
            ?? SettingsDomain.app(bundleIdentifier: appInfo.bundleIdentifier)
        let preferences = UserDefaultsPreferenceStore(settings)
        let fileSystem: FileSystemGateway = FileSystemRepository()
        // One of each for the whole app: a quit ends what they are at (``fileWork``).
        let copier = FileManagerCopier()
        // A zip tells the time in the user's time zone, the one the system has now and after a change.
        let archive = ZipArchiveWriter(timeZone: .autoupdatingCurrent)
        let files = ChosenFiles()
        let access = SecurityScopedAccess()
        let now: @Sendable () -> Date = { Date() }
        let newID: @Sendable () -> UUID = { UUID() }
        let sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

        // The log's search matches text the way the user's language does — the language the system has now and after
        // a change. Developer mode is a setting: the log keeps lines only while it is on. A saved copy starts with the
        // build and the system, under the Info.plist's own name.
        let copyHeading = DeveloperLogCopyHeading(app: appInfo.fileStem, version: appInfo.version ?? "",
                                                  build: appInfo.build ?? "",
                                                  bundleIdentifier: appInfo.bundleIdentifier,
                                                  system: ProcessInfo.processInfo.operatingSystemVersion)
        let logFolder = testRun.map(TestRunStorage.emptiedFolder) ?? SupportFolder.named(CompositionRoot.supportFolder)
        let logFile = DeveloperLogFile(folder: logFolder, timeZone: .autoupdatingCurrent, heading: copyHeading)
        let developerLog = DeveloperLog(book: DeveloperLogBook(store: logFile, preferences: preferences),
                                        now: now, timeZone: .autoupdatingCurrent, newID: newID,
                                        locale: .autoupdatingCurrent, words: { $0.text })
        self.developerLog = developerLog
        let writeDeveloperLog: DeveloperLogWriter = { lines in developerLog.append(lines) }
        // A launch the tests started asks the system for nothing and posts nothing.
        let banners = testRun == nil ? NotificationBanners() : nil
        let resultBanners: any ResultBanners = if let banners { banners } else { SilentBanners() }
        let notifications = ResultNotifications(settings: NotificationSettings(store: preferences),
                                                banners: resultBanners, sleep: sleep)

        let contentViewModel = ContentViewModel(
            buildPlan: BuildNormalizationPlanUseCase(fileSystem: fileSystem, newID: newID),
            holdAccess: HoldAccessUseCase(access: access),
            normalizePlan: NormalizePlanUseCase(fileSystem: fileSystem),
            options: ConversionOptions(store: preferences),
            copyNames: CopyNamesUseCase(clipboard: GeneralPasteboard()),
            revealFiles: RevealFilesUseCase(revealer: FinderRevealing())
        )

        let compression = FileCompression(
            compress: CompressFilesUseCase(fileSystem: fileSystem, archive: archive),
            holdAccess: HoldAccessUseCase(access: access),
            revealFiles: RevealFilesUseCase(revealer: FinderRevealing())
        )

        // The watched-folder engine: the real POSIX gateway, FSEvents, security-scoped bookmarks and access, and the
        // result banner. Tests build it with fakes for all of them.
        let watchedFolders = WatchedFolderCoordinator(
            library: WatchedFolders(store: PreferenceWatchedFolderStore(settings),
                                    bookmarks: SecurityScopedFolderBookmarks(), access: access,
                                    events: FSEventsFolderEventSource(), newID: newID),
            scan: ScanWatchedFolderUseCase(fileSystem: fileSystem, newID: newID),
            copy: CopyIntoFolderUseCase(fileSystem: fileSystem, copier: copier),
            now: now,
            newID: newID,
            notify: { result, folderName in
                Task { await notifications.reportWatchedFolderResult(result, folderName: folderName) }
            }
        )

        contentViewModel.developerLog = writeDeveloperLog
        compression.developerLog = writeDeveloperLog
        watchedFolders.developerLog = writeDeveloperLog
        notifications.developerLog = writeDeveloperLog

        let fileConversion = FileConversion(normalizer: HeadlessNormalizer(fileSystem: fileSystem, access: access,
                                                                           newID: newID))
        let lists = ItemLists(store: preferences)
        let system: AppSystem = testRun == nil
            ? MacAppSystem(appURL: Bundle.main.bundleURL, settings: settings, sleep: sleep)
            : TestRunAppSystem(appURL: Bundle.main.bundleURL, settings: settings)
        // A pane from outside the repository keeps its values in the app's settings, under the keys its provider
        // lists — the data layer opens those and never the app's own.
        let extraPaneProvider = BrandComposition.extraPaneProvider
        let paneValues = PaneValues(UserDefaultsPaneValues(settings, keys: extraPaneProvider?.keptKeys ?? []))
        let extraPanes = ExtraPanes(provider: extraPaneProvider, appInfo: appInfo, settings: paneValues)
        // A feature from outside the repository: its switches that travel with an export now, the feature itself last.
        // What it remembers goes in the app's settings like a pane's, under the keys it lists.
        let extraFeatureType = BrandComposition.extraFeature

        let keptLists = KeptLists(lists: lists, watchedFolders: watchedFolders)

        self.fileWork = FileWork(endFileWork: EndFileWorkUseCase(fileSystem: fileSystem, copier: copier,
                                                                 archive: archive))
        self.appInfo = appInfo
        self.contentViewModel = contentViewModel
        self.compression = compression
        self.watchedFolders = watchedFolders
        self.quickOptions = keptLists.quickOptions
        self.watchedQuickOptions = keptLists.watchedQuickOptions
        self.rowActions = keptLists.rowActions
        self.watchedRowActions = keptLists.watchedRowActions
        self.appSettings = AppSettingsViewModel(
            interface: InterfaceSettings(store: preferences, system: system),
            launchAtLogin: LaunchAtLogin(system: system),
            // The screens, the build's extra panes and its feature name the state of theirs that travels with an
            // export.
            transfer: SettingsTransfer(
                archive: UserDefaultsSettingsArchive(settings,
                                                     extraPortableKeys: PortableViewState.keys
                                                         .union(extraPanes.portableKeys)
                                                         .union(extraFeatureType?.archivedBoolKeys ?? [])),
                files: files),
            now: now,
            // A suggested export name tells the time in the user's time zone — the one the system has now and after a
            // change.
            timeZone: .autoupdatingCurrent,
            sleep: sleep,
            rereadLists: keptLists.reread
        )
        self.notifications = notifications
        self.banners = banners
        // The lists' text order and dates in the user's language — Finder's order, and the locale, calendar and time
        // zone the system has now and after a change.
        self.fileDetails = FileDetails(
            readMetadata: ReadFileMetadataUseCase(reader: ResourceValuesMetadataReader()),
            language: ListLocale(locale: .autoupdatingCurrent, calendar: .autoupdatingCurrent,
                                 timeZone: .autoupdatingCurrent, collate: { $0.localizedStandardCompare($1) }))
        self.expansionPopup = ExpansionPopupPanel()
        self.fileConversion = fileConversion
        self.serviceProvider = ServiceProvider(conversion: fileConversion, contentViewModel: contentViewModel,
                                               compression: compression, notifications: notifications,
                                               developerLog: developerLog)
        self.summonShortcuts = SummonShortcutsViewModel(
            shortcuts: SummonShortcuts(shortcuts: testRun == nil ? KeyboardShortcutsGlobalShortcuts()
                                                                 : TestRunGlobalShortcuts()))
        self.windowRequests = WindowRequests()
        self.windowRestoration = WindowRestoration(defaults: settings.defaults)
        self.appStorage = settings.defaults
        self.extraPanes = extraPanes
        let extraFeature = extraFeatureType?.make(in: ExtraFeatureContext(
            version: appInfo.version ?? "",
            settings: PaneValues(UserDefaultsPaneValues(settings, keys: extraFeatureType?.keptKeys ?? []))))
        self.extraFeature = extraFeature
        // What the panes write, the feature hears of — it may show something that follows it.
        paneValues.written = { [weak extraFeature] key in extraFeature?.paneValueChanged(forKey: key) }
    }
}

/// What a pane or a feature from outside the repository remembers, as the screens' contract asks for it, kept by the
/// data layer — the two meet only here. The calls are passed on, and `written` is told the key after each write.
private final class PaneValues: ExtraPaneSettings {
    private let values: UserDefaultsPaneValues
    /// Set once there is someone to tell.
    var written: (String) -> Void = { _ in }

    init(_ values: UserDefaultsPaneValues) {
        self.values = values
    }

    func string(forKey key: String) -> String? { values.string(forKey: key) }
    func setString(_ value: String, forKey key: String) { values.setString(value, forKey: key); written(key) }
    func bool(forKey key: String) -> Bool? { values.bool(forKey: key) }
    func setBool(_ value: Bool, forKey key: String) { values.setBool(value, forKey: key); written(key) }
    func int(forKey key: String) -> Int? { values.int(forKey: key) }
    func setInt(_ value: Int, forKey key: String) { values.setInt(value, forKey: key); written(key) }
    func removeValue(forKey key: String) { values.removeValue(forKey: key); written(key) }
}
