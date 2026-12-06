import SwiftUI
import WeatherCore

struct LocationListView: View {
    @Environment(Store<AppFeature>.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showingAddLocation = false

    private var places: PlacesFeature.State { store.state.places }
    private var location: LocationFeature.State { store.state.location }

    var body: some View {
        NavigationView {
            List {
                Section {
                    Button(action: {
                        store.dispatch(.useCurrentLocationTapped(at: Date()))
                        dismiss()
                    }) {
                        HStack {
                            Image(systemName: "location.fill")
                                .foregroundColor(.white)
                                .font(.system(size: 16, weight: .semibold))
                                .frame(width: 28, height: 28)
                                .background(Color.blue)
                                .clipShape(Circle())
                            
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Use Current Location")
                                    .font(.headline)
                                    .foregroundColor(.primary)
                                
                                Text("Always shows weather for your current location")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                            
                            if location.isLocating {
                                ProgressView()
                                    .scaleEffect(0.8)
                            } else if places.selected?.kind == .current {
                                Image(systemName: "checkmark")
                                    .foregroundColor(.blue)
                                    .font(.headline)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(PlainButtonStyle())
                } header: {
                    Text("Current Location")
                } footer: {
                    if let failure = location.failure {
                        Text(failure.message)
                            .foregroundColor(.red)
                    } else {
                        Text("This is the recommended option for most accurate weather information.")
                    }
                }
                
                if let current = places.current {
                    Section("Detected Location") {
                        LocationRow(place: current, isSelected: false) {
                            // Shown for reference; use the button above to select it.
                        }
                        .disabled(true)
                        .opacity(0.7)
                    }
                }

                if !places.saved.isEmpty {
                    Section("Saved Locations") {
                        ForEach(places.saved) { place in
                            LocationRow(place: place, isSelected: places.selected?.id == place.id) {
                                store.dispatch(.selected(place.id, at: Date()))
                                dismiss()
                            }
                        }
                        .onDelete { store.dispatch(.places(.remove(at: $0))) }
                    }
                }
            }
            .navigationTitle("Locations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingAddLocation = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddLocation) {
            LocationSearchView()
        }
    }
}

struct LocationRow: View {
    let place: Place
    let isSelected: Bool
    let onTap: () -> Void
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(place.name)
                    .font(.headline)
                
                if place.kind == .current {
                    Text("Current Location")
                        .font(.caption)
                        .foregroundColor(.blue)
                } else {
                    Text("\(place.coordinate.latitude, specifier: "%.4f"), \(place.coordinate.longitude, specifier: "%.4f")")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            Spacer()
            
            if isSelected {
                Image(systemName: "checkmark")
                    .foregroundColor(.blue)
                    .font(.headline)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onTap()
        }
    }
}
