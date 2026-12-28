import SwiftUI
import WeatherCore

/// The Locations sheet used in compact widths: the card list plus a Done button.
struct LocationListView: View {
    let window: WindowID
    let onAdd: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LocationCardsList(window: window, onChoose: { dismiss() }, onAdd: onAdd)
                .navigationTitle("Locations")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// One card per place, "My Location" first, then saved places. Every card is tappable;
/// the selected one carries a checkmark. Shown in the compact Locations sheet and as the
/// sidebar of the regular-width split view, so it only reports what the person wants through
/// `onChoose` and `onAdd` rather than presenting or dismissing anything itself.
struct LocationCardsList: View {
    let window: WindowID
    /// Set in the sidebar only, which gets a button for it.
    var onHideSidebar: (() -> Void)?
    let onChoose: () -> Void
    let onAdd: () -> Void

    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.isOverScenery) private var isOverScenery

    private var isSidebar: Bool { onHideSidebar != nil }
    private var places: PlacesFeature.State { store.state.places }
    private var location: LocationFeature.State { store.state.location }

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.everyMinute) { context in
                List {
                    Section {
                        currentCard(now: context.date)
                        ForEach(places.saved) { place in
                            Button {
                                store.dispatch(.selected(place.id, in: window, at: Date()))
                                onChoose()
                            } label: {
                                LocationCard(model: model(for: place, now: context.date), now: context.date)
                            }
                            .cardRow()
                            // Pointer and keyboard users have no swipe; offer removal here too.
                            .contextMenu {
                                openInNewWindowButton(for: place)
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    remove(place)
                                }
                            }
                        }
                        .onDelete { store.dispatch(.places(.remove(at: $0))) }
                    }
                }
                // Pinned below the list so it stays visible however many places there are.
                .safeAreaInset(edge: .bottom) {
                    if !isSidebar { removeHint.background(.ultraThinMaterial) }
                }
            }
            // Below the cards here, with no band behind it, so the scenery shows through.
            if isSidebar { removeHint }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .accessibilityLabel("Add a Place")
                }
            }
            if let onHideSidebar {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Hide Sidebar", systemImage: "sidebar.leading", action: onHideSidebar)
                }
            }
        }
        .onAppear { store.dispatch(.locationsOpened(at: Date())) }
        // A place added from search gets its card summary straight away.
        .onChange(of: places.saved) { store.dispatch(.locationsOpened(at: Date())) }
    }

    @ViewBuilder
    private var removeHint: some View {
        if !places.saved.isEmpty {
            Text("Swipe left on a place to remove it.")
                .font(.footnote)
                .foregroundStyle(.cardSecondary)
                .shadow(color: .black.opacity(isOverScenery ? 0.55 : 0), radius: 1.5)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func openInNewWindowButton(for place: Place) -> some View {
        if supportsMultipleWindows {
            Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                openWindow(value: WindowRequest(place: place.id))
            }
        }
    }

    private func remove(_ place: Place) {
        guard let index = places.saved.firstIndex(where: { $0.id == place.id }) else { return }
        store.dispatch(.places(.remove(at: IndexSet(integer: index))))
    }

    private func model(for place: Place, now: Date) -> LocationCardModel {
        LocationCardModel(place: place, summary: store.state.cardSummary(for: place.coordinate, now: now),
                          isSelected: store.state.place(in: window)?.id == place.id)
    }

    @ViewBuilder
    private func currentCard(now: Date) -> some View {
        if let current = places.current {
            Button {
                store.dispatch(.useCurrentLocationTapped(in: window, at: Date()))
                onChoose()
            } label: {
                LocationCard(model: model(for: current, now: now), now: now)
            }
            .cardRow()
            .contextMenu { openInNewWindowButton(for: current) }
        } else if location.failure == .denied {
            Button {
                if let url = URL(string: "app-settings:") { openURL(url) }
            } label: {
                LocationStatusCard(message: "Location access is off", isError: true, trailing: .settings)
            }
            .cardRow()
        } else if location.failure != nil {
            Button {
                store.dispatch(.useCurrentLocationTapped(in: window, at: Date()))
            } label: {
                LocationStatusCard(message: "Couldn't find you. Tap to retry.", isError: false, trailing: .none)
            }
            .cardRow()
        } else {
            LocationStatusCard(message: "Locating…", isError: false, trailing: .progress)
                .cardRow()
        }
    }
}

// MARK: - Cards

private enum CardMetrics {
    static let padding: CGFloat = 16
    static let cornerRadius: CGFloat = 16
    static let rowSpacing: CGFloat = 4
}

private extension View {
    /// A card as a list row: no separator or row background, so the card's own shape shows,
    /// while swipe-to-delete keeps working.
    func cardRow() -> some View {
        buttonStyle(.plain)
            .chosenAppearance()
            .listRowInsets(EdgeInsets(top: CardMetrics.rowSpacing, leading: 0,
                                      bottom: CardMetrics.rowSpacing, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    func cardBackground() -> some View {
        padding(CardMetrics.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: .rect(cornerRadius: CardMetrics.cornerRadius))
            .contentShape(.rect(cornerRadius: CardMetrics.cornerRadius))
    }
}

struct LocationCard: View {
    let model: LocationCardModel
    let now: Date

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // One item per line: side by side, large text breaks inside words.
                VStack(alignment: .leading, spacing: 4) {
                    title
                    detail
                    // Beside the short temperature, so the name gets the full width.
                    HStack {
                        temperatureText
                        Spacer(minLength: 8)
                        if model.isSelected { checkmark }
                    }
                    conditionLine
                    highLowText
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        detail
                        conditionLine
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .trailing, spacing: 4) {
                        temperatureText
                        Spacer(minLength: 0)
                        highLowText
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    // Always laid out, so temperatures line up whether or not a card is selected.
                    checkmark
                        .opacity(model.isSelected ? 1 : 0)
                }
            }
        }
        // Equal-height columns: the high/low sits level with the condition line on every card.
        .fixedSize(horizontal: false, vertical: true)
        .cardBackground()
        // One spoken label built from the model, rather than merging the child views.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.accessibilityLabel(at: now))
        .accessibilityAddTraits(model.isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var title: some View {
        HStack(spacing: 6) {
            Text(model.title)
                .font(.headline)
            if model.isCurrent {
                Image(systemName: "location.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Region and local time on one line if they fit, otherwise on lines of their own.
    private var detail: some View {
        let time = model.localTime(at: now)
        return ViewThatFits(in: .horizontal) {
            Text([model.detail.isEmpty ? nil : model.detail, time].compactMap { $0 }.joined(separator: " · "))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                if !model.detail.isEmpty { Text(model.detail) }
                if let time { Text(time) }
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    private var temperatureText: some View {
        Text(temperature)
            .font(.largeTitle)
            .fontWeight(.light)
            .foregroundStyle(isPending ? .tertiary : .primary)
    }

    @ViewBuilder
    private var highLowText: some View {
        if case let .shown(_, highLow?, _, _) = model.weather {
            Text(highLow)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.headline)
            .foregroundStyle(.tint)
            .padding(.top, 2)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var conditionLine: some View {
        switch model.weather {
        case let .shown(_, _, condition, symbolName):
            HStack(spacing: 6) {
                // Multicolor symbols draw white parts that vanish on a white card.
                Image(systemName: symbolName)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 20, minHeight: 18)
                Text(condition)
            }
            .font(.subheadline)
        case .unavailable:
            Text("Weather unavailable")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .pending:
            EmptyView()
        }
    }

    private var temperature: String {
        if case let .shown(temperature, _, _, _) = model.weather { return temperature }
        return "—°"
    }

    private var isPending: Bool {
        if case .shown = model.weather { return false }
        return true
    }
}

/// The "My Location" card before there is a place to show: locating, access off, or failed.
private struct LocationStatusCard: View {
    enum Trailing { case none, progress, settings }

    let message: String
    let isError: Bool
    let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("My Location")
                        .font(.headline)
                    Image(systemName: "location.fill")
                        .font(.caption)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            }
            Spacer()
            switch trailing {
            case .none: EmptyView()
            case .progress: ProgressView()
            case .settings:
                Text("Settings")
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.tint)
            }
        }
        .cardBackground()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("My Location, \(message)")
        .accessibilityAddTraits(trailing == .progress ? [] : .isButton)
    }
}
