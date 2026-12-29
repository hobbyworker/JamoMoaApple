import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Presentation

/// Names of `UserDefaults` keys read by `@AppStorage` in developer-mode UI —
/// view state, so the screens keep it. Centralised so the same string isn't
/// sprinkled across the view files that read it. Developer mode itself is a
/// setting (``DeveloperLog/isRecording``): it decides what the log keeps.
enum DeveloperModeKey {
    /// Per-window "always on top" preference for the log window. Kept
    /// separate from the main window's equivalent so the two windows can have
    /// independent levels.
    static let logWindowAlwaysOnTop = "developerMode.logWindow.alwaysOnTop"
}

/// Developer-mode log viewer (see ``DeveloperLog``). Displays ``DeveloperLog`` rows with timestamp +
/// message in a selectable monospaced column, with a top search field for
/// substring filtering and a bottom ``LogQuickOptionsBar`` carrying the
/// always-on-top toggle, jump-to-latest, save-to-file, and clear-log
/// actions.
///
/// Auto-scrolls to the newest entry when one is appended while the user is
/// parked at the bottom — the "bottom magnet" pattern. Scrolling up releases
/// the magnet so reading an older entry isn't yanked away by a fresh log
/// line; scrolling back down reattaches. The "am I at the bottom?" check
/// is done via ``ScrollAtBottomObserver`` — an AppKit bridge that listens
/// to the underlying `NSScrollView`'s bounds notifications directly,
/// because pure-SwiftUI alternatives (LazyVStack marker `onAppear` /
/// GeometryReader + named coord space) don't fire reliably on every scroll
/// tick on macOS 14.
struct LogWindowView: View {
    @Bindable var log: DeveloperLog
    /// The app's file-name stem, for the saved log's suggested name.
    let appInfo: AppInfo
    /// Where this window's open state is kept between launches.
    let restoration: WindowRestoration
    @AppStorage(DeveloperModeKey.logWindowAlwaysOnTop)
    private var alwaysOnTop = false
    @Environment(\.dismissWindow) private var dismissWindow

    /// Magnet state. Updated by ``ScrollAtBottomObserver`` whenever the
    /// underlying `NSScrollView`'s contentView bounds (scroll position) or
    /// documentView frame (content size) changes. Initial `true` so a freshly
    /// opened window doesn't briefly flash the Jump button before the
    /// observer has wired in.
    @State private var isAtBottom = true

    /// Substring the user is searching for. Empty string means no filter.
    @State private var searchText = ""

    /// Tolerance band — within this many points of the bottom still counts
    /// as "at the bottom" so the magnet doesn't release on a single-pixel
    /// rounding drift after an append animation.
    private static let bottomTolerance: CGFloat = 24

    /// ID of the tail marker view. Used both as the scroll target (so a
    /// scroll-to-bottom lands on the *true* content bottom, not on the last
    /// entry — which would leave the trailing padding + marker uncovered
    /// and create a "almost there" gap) and to keep the marker addressable
    /// from `ScrollViewReader`.
    private static let tailID = "logwindow.tail"

    /// Width reserved on the right of the content for the vertical scroller.
    /// Same trick ``PlanListView`` uses — even with a legacy NSScrollView
    /// configured to keep its scroller always visible, SwiftUI's own layout
    /// can still flex its content frame by a few points the moment overflow
    /// kicks in. Subtracting a fixed gutter from the LazyVStack's width
    /// pins the content area so the layout never reflows when overflow
    /// toggles (CSS `scrollbar-gutter: stable` equivalent).
    private static let scrollbarGutter: CGFloat = 16

    /// Entries currently shown — the log's rows matching ``searchText``, every row when it is empty. The log
    /// matches the message text only (timestamps are uniform and not useful as search targets).
    private var visibleEntries: [DeveloperLogRow] {
        log.rows(matching: searchText)
    }

    var body: some View {
        // Measure window-content width *here*, outside the ScrollView.
        // Earlier we measured inside the ScrollView, but SwiftUI's ScrollView
        // computes its inner content area differently depending on whether
        // overflow exists (with or without the system's overlay scrollbar
        // taking transient space, regardless of our `legacy` setting). That
        // showed up as the "text rows shift left a few points the moment a
        // scrollbar appears" bug. Reading the outer width gives a value
        // that's stable no matter what the inner ScrollView does.
        GeometryReader { outerGeo in
            let contentWidth = max(0, outerGeo.size.width - Self.scrollbarGutter)

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    searchBar
                    Divider()
                    logScroll(contentWidth: contentWidth)
                    Divider()
                    LogQuickOptionsBar(
                        alwaysOnTop: $alwaysOnTop,
                        log: log,
                        canJumpToBottom: !isAtBottom,
                        canSaveLog: log.canExport(visibleEntries),
                        onJumpToBottom: {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo(Self.tailID, anchor: .bottom)
                            }
                        },
                        onSaveLog: { saveLog() }
                    )
                }
                .onChange(of: log.rows.count) { _, _ in
                    guard isAtBottom, !visibleEntries.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(Self.tailID, anchor: .bottom)
                    }
                }
                .onAppear {
                    // Initial open with a non-empty buffer (window closed
                    // earlier in the session, or restored at launch with
                    // persisted log) — land on the bottom straight away
                    // instead of waiting for the next append to drag us there.
                    if !visibleEntries.isEmpty {
                        proxy.scrollTo(Self.tailID, anchor: .bottom)
                    }
                }
            }
        }
        .frame(minWidth: 500, minHeight: 360)
        // A copy that couldn't be saved. What to tell is the log's; this only shows it.
        .alert("Couldn't Save Log",
               isPresented: Binding(get: { log.copyFailure != nil }, set: { if !$0 { log.dismissCopyFailure() } }),
               presenting: log.copyFailure) { _ in
        } message: { reason in
            Text(verbatim: reason.text)
        }
        .background(WindowConfigurator(keepsOnTop: alwaysOnTop))
        .background(WindowOpenStateTracker(windowID: WindowID.log, restoration: restoration))
        // Whichever way developer mode goes off — its switch, a settings file, a reset — the window follows.
        .onChange(of: log.offersWindow) { _, isOffered in
            if !isOffered { dismissWindow(id: WindowID.log) }
        }
    }

    private var searchBar: some View {
        SearchField(text: $searchText, placeholder: String(localized: "Search log"))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }

    /// `contentWidth` is `outerWidth − scrollbarGutter`, measured at body
    /// level. Pinning the LazyVStack to that fixed width — instead of
    /// letting SwiftUI's ScrollView decide — keeps the rows in the same
    /// horizontal position whether the inner ScrollView is currently
    /// rendering a scrollbar or not.
    private func logScroll(contentWidth: CGFloat) -> some View {
        ScrollView {
            // `alignment: .leading` is load-bearing here. The inner VStack's
            // width tracks the ScrollView's content area, which shrinks by
            // the scroller's gutter the moment overflow kicks in. A default
            // (centered) VStack would then re-center its only sized child —
            // the LazyVStack frame — and the visible text would jump
            // leftward by half the gutter width as scrolling becomes
            // possible. Leading alignment pins the LazyVStack to X=0 of the
            // VStack so its position is the same in both states.
            VStack(alignment: .leading, spacing: 0) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if visibleEntries.isEmpty {
                        Text(searchText.isEmpty
                             ? String(localized: "No log entries yet.")
                             : String(localized: "No matching entries."))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 20)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        ForEach(visibleEntries) { entry in
                            LogEntryRow(entry: entry).id(entry.id)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .textSelection(.enabled)
                .frame(width: contentWidth, alignment: .leading)

                // Tail marker — `scrollTo(tailID, anchor: .bottom)` lands
                // on this so the scroll reaches the *true* content bottom
                // rather than stopping one row's padding short of it.
                Color.clear
                    .frame(height: 1)
                    .id(Self.tailID)

                // Native scroll observer — finds the underlying NSScrollView
                // and listens to its bounds notifications. Drives
                // ``isAtBottom`` (which gates the Jump button) and also
                // forces legacy scroller style on the NSScrollView so the
                // visible scrollbar always shows in the reserved gutter.
                // (The width pinning above is what actually stops the
                // layout shift; the legacy setting is for the *visual*
                // always-on scrollbar.)
                ScrollAtBottomObserver(
                    isAtBottom: $isAtBottom,
                    tolerance: Self.bottomTolerance
                )
                .frame(width: 0, height: 0)
            }
        }
    }

    /// Writes the currently visible entries to a user-chosen plain-text
    /// file via `NSSavePanel`. Respects the active search filter — if a
    /// search is on, the export contains only the visible subset, which
    /// matches the user's expectation that "save" captures what they see.
    /// The full-buffer copy is one click away (clear the search field
    /// first).
    private func saveLog() {
        let snapshot = visibleEntries
        guard log.canExport(snapshot) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = UTType(filenameExtension: log.copyFileExtension).map { [$0] } ?? []
        panel.nameFieldStringValue = log.suggestedCopyName(fileStem: appInfo.fileStem)
        panel.title = String(localized: "Save Log")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        log.export(snapshot, to: url)
    }
}

/// Native `NSSearchField` wrapper — rounded bezel, magnifying-glass leading
/// icon, and the built-in clear (✕) button on the trailing side. We use the
/// AppKit control instead of a styled SwiftUI `TextField` so the affordances
/// match the rest of macOS exactly (font, focus ring, recent-searches
/// support if we ever want it).
///
/// The search follows the finished text. While an input method composes a
/// letter — Hangul, kana, pinyin — the field's string carries it unfinished
/// (`ㄷ`, `단ㅊ`), and a search for that matches nothing. The field's own live
/// action sends such strings, and skips sends when keys come fast, so the
/// last one sent could leave the list empty while the field shows a finished
/// word. Every change reaches the delegate, and the search gets the text
/// without its marked part.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        // The clear button and Return come through the action.
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed(_:))
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        // Measured without the marked part, like `text`: the letter being composed stays in the field.
        if Coordinator.finishedText(of: nsView) != text {
            nsView.stringValue = text
        }
        nsView.placeholderString = placeholder
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        /// Typing, deleting, pasting — every change to the text.
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            publish(field)
        }

        @objc func changed(_ sender: NSSearchField) {
            publish(sender)
        }

        private func publish(_ field: NSSearchField) {
            let finished = Self.finishedText(of: field)
            if text.wrappedValue != finished {
                text.wrappedValue = finished
            }
        }

        /// The field's text without the letter an input method is still composing.
        static func finishedText(of field: NSSearchField) -> String {
            guard let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() else {
                return field.stringValue
            }
            return (editor.string as NSString).replacingCharacters(in: editor.markedRange(), with: "")
        }
    }
}

/// Bridges to the AppKit `NSScrollView` that SwiftUI builds the surrounding
/// `ScrollView` on, and pushes `isAtBottom` updates whenever scroll position
/// or content size changes. Placed as a 0×0 view inside the SwiftUI
/// `ScrollView`'s content so its `enclosingScrollView` resolves to the right
/// host.
///
/// We had a pure-SwiftUI GeometryReader version of this before and it didn't
/// work — macOS 14 doesn't re-evaluate that reader on every scroll tick, so
/// the magnet would never detect the user scrolling up and the Jump button
/// stayed hidden. The AppKit observer fires synchronously on every bounds
/// change.
private struct ScrollAtBottomObserver: NSViewRepresentable {
    @Binding var isAtBottom: Bool
    let tolerance: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = Observer()
        view.tolerance = tolerance
        view.onChange = { newValue in
            Task { @MainActor in
                if isAtBottom != newValue { isAtBottom = newValue }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let observer = nsView as? Observer else { return }
        observer.tolerance = tolerance
        observer.onChange = { newValue in
            Task { @MainActor in
                if isAtBottom != newValue { isAtBottom = newValue }
            }
        }
        // Content can grow without the bounds changing (new entry appended
        // while user was already at the bottom — documentView frame grows,
        // contentView bounds origin stays). Re-check on every SwiftUI update.
        observer.recheck()
    }

    private final class Observer: NSView {
        var onChange: ((Bool) -> Void)?
        var tolerance: CGFloat = 24

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }

        /// Resolve the host `NSScrollView`, force always-visible legacy
        /// scrollers (so the gutter is reserved and the content doesn't
        /// reflow when overflow toggles), and hook bounds/frame
        /// notifications. SwiftUI sometimes mounts the representable before
        /// the surrounding NSScrollView is in place, so we retry on the next
        /// runloop tick if `enclosingScrollView` isn't ready yet.
        private func attach() {
            NotificationCenter.default.removeObserver(self)
            guard let sv = enclosingScrollView else {
                DispatchQueue.main.async { [weak self] in self?.attach() }
                return
            }
            // CSS `scrollbar-gutter: stable` equivalent. Default macOS
            // overlay scrollers fade in/out and sit on top of content, which
            // means the layout reflows the instant overflow first occurs.
            // Legacy scrollers take a fixed gutter on the right and stay
            // visible, removing the shift.
            sv.scrollerStyle = .legacy
            sv.hasVerticalScroller = true
            sv.autohidesScrollers = false

            sv.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrollChanged(_:)),
                name: NSView.boundsDidChangeNotification,
                object: sv.contentView
            )
            if let doc = sv.documentView {
                doc.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(scrollChanged(_:)),
                    name: NSView.frameDidChangeNotification,
                    object: doc
                )
            }
            recheck()
        }

        @objc private func scrollChanged(_ notification: Notification) {
            recheck()
        }

        func recheck() {
            guard let sv = enclosingScrollView,
                  let doc = sv.documentView else {
                onChange?(true)
                return
            }
            let contentHeight = doc.frame.height
            let viewportHeight = sv.contentView.bounds.height
            let scrollOffset = sv.contentView.bounds.origin.y

            let atBottom: Bool
            if contentHeight <= viewportHeight {
                atBottom = true
            } else {
                let viewportBottomInContent = scrollOffset + viewportHeight
                atBottom = viewportBottomInContent >= contentHeight - tolerance
            }
            onChange?(atBottom)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}

private struct LogEntryRow: View {
    let entry: DeveloperLogRow

    /// The time zone dates on screen are in — the system's, as SwiftUI hands
    /// it to every view.
    @Environment(\.timeZone) private var timeZone

    /// Fixed-format timestamp, `HH:mm:ss` — locale-independent on purpose so
    /// log lines stay grep-friendly across users sharing screenshots/snippets.
    /// A format value, not a formatter object kept for the process.
    private var timeFormat: Date.VerbatimFormatStyle {
        Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: timeZone, calendar: Calendar(identifier: .gregorian))
    }

    /// The moment to the nearest millisecond. A format style cuts the
    /// fraction off where `DateFormatter` rounded it, so a time half a
    /// millisecond short of a second read one second apart between the two.
    private var shownTime: Date {
        Date(timeIntervalSinceReferenceDate: (entry.timestamp.timeIntervalSinceReferenceDate * 1000).rounded() / 1000)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(timeFormat.format(shownTime))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Text(entry.message)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(.callout, design: .monospaced))
    }
}

/// Quick-option bar for the log window. Modeled on ``QuickOptionsBar`` but
/// owns its own controls. Two zones with different visibility rules:
///   - the collapsible **Quick Options** section holds only the per-window
///     "always on top" flag (a *preference*, fine to tuck away);
///   - the row of action buttons (save, jump-to-latest, clear) sits *below*
///     the collapsible section and is **always shown**, regardless of the
///     expand/collapse state — these are frequent log-maintenance actions the
///     user shouldn't have to expand a panel to reach.
private struct LogQuickOptionsBar: View {
    @Binding var alwaysOnTop: Bool
    @Bindable var log: DeveloperLog
    /// `true` when the user has scrolled away from the bottom — the only
    /// time pressing **Jump to latest** would actually move them.
    let canJumpToBottom: Bool
    /// `false` when there's nothing visible to save (empty log, or search
    /// active with no matches).
    let canSaveLog: Bool
    /// Triggered by **Jump to latest**. Owned at the parent so it can reach
    /// the surrounding `ScrollViewReader` proxy.
    let onJumpToBottom: () -> Void
    /// Triggered by **Save Log…**. Owned at the parent because the save
    /// flow needs the current `searchText` to decide what to write.
    let onSaveLog: () -> Void

    @State private var isExpanded = true

    var body: some View {
        VStack(spacing: 0) {
            header

            // Collapsible zone — preference only.
            if isExpanded {
                Divider()
                optionToggle
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }

            // Always-visible zone — log-maintenance actions stay reachable
            // whether or not Quick Options is expanded.
            Divider()
            actionButtons
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
        }
        .animation(.easeInOut(duration: 0.2), value: isExpanded)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text("Quick Options")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .spoken(asDisclosureOf: "Quick Options", isExpanded: isExpanded)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    /// The one collapsible control — the per-window "always on top" flag.
    private var optionToggle: some View {
        Toggle(isOn: $alwaysOnTop) {
            Text("Always on top")
        }
            .help(Text("Keeps the log window above other apps' windows so nothing covers it."))
            .toggleStyle(.checkbox)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Always-visible log-maintenance actions: save to file (left), jump to
    /// latest + clear (right).
    private var actionButtons: some View {
        HStack {
            Button(action: onSaveLog) {
                Text("Save Log…")
            }
                .disabled(!canSaveLog)
            Spacer()
            Button(action: onJumpToBottom) {
                Text("Jump to latest")
            }
                .disabled(!canJumpToBottom)
            Button {
                log.clear()
            } label: {
                Text("Clear Log")
            }
                .disabled(log.rows.isEmpty)
        }
    }
}
