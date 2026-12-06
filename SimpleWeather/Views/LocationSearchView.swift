import SwiftUI
import WeatherCore

/// Thin view over `SearchFeature`: it renders `store.state.search` and dispatches actions.
struct LocationSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store<AppFeature>.self) private var store

    private var search: SearchFeature.State { store.state.search }

    private var query: Binding<String> {
        Binding(get: { search.query }, set: { store.dispatch(.search(.queryChanged($0))) })
    }

    private var canSearch: Bool {
        !search.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationView {
            VStack {
                HStack {
                    TextField("Search for a city", text: query)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .submitLabel(.search)
                        .onSubmit { store.dispatch(.search(.submitted)) }
                    Button("Search") { store.dispatch(.search(.submitted)) }
                        .disabled(!canSearch)
                }
                .padding()

                content
            }
            .navigationTitle("Add Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onDisappear { store.dispatch(.search(.reset)) }
    }

    @ViewBuilder
    private var content: some View {
        switch search.status {
        case .searching:
            ProgressView("Searching...").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(message):
            Text(message)
                .foregroundColor(.red)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .finished where search.results.isEmpty:
            Text("No locations found")
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .idle, .finished:
            List(search.results, id: \.coordinate) { candidate in
                LocationSearchResultRow(candidate: candidate) { add(candidate) }
            }
        }
    }

    private func add(_ candidate: PlaceCandidate) {
        store.dispatch(.places(.add(candidate, id: PlaceID(rawValue: UUID()))))
        dismiss()
    }
}

struct LocationSearchResultRow: View {
    let candidate: PlaceCandidate
    let onAdd: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(candidate.name).font(.headline)
                Text("\(candidate.coordinate.latitude, specifier: "%.4f"), \(candidate.coordinate.longitude, specifier: "%.4f")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Add", action: onAdd).buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}
