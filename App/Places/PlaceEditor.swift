import SwiftUI
import ZazaCore

/// Guardar o editar una ubicación: nombre, carpeta e icono.
struct PlaceEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var place: SavedPlace
    @State private var newFolder = ""
    @State private var addingFolder = false
    let isNew: Bool

    init(place: SavedPlace, isNew: Bool) {
        _place = State(initialValue: place)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("place.name_hint", text: $place.name)
                        .textInputAutocapitalization(.sentences)
                    if !place.address.isEmpty {
                        Text(place.address).font(.footnote).foregroundStyle(Color.textSecondary)
                    }
                }
                Section("place.save_in") {
                    Picker("place.folder", selection: $place.folder) {
                        Text("place.no_folder").tag("")
                        ForEach(model.places.folderNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                        if !newFolder.isEmpty && !model.places.folderNames.contains(newFolder) {
                            Text(newFolder).tag(newFolder)
                        }
                    }
                    Button("folder.new") { addingFolder = true }
                }
                Section("place.icon_title") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                        ForEach(PlaceIcons.choices, id: \.self) { key in
                            Button {
                                place.icon = key
                            } label: {
                                Image(systemName: PlaceIcons.symbol(key))
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(place.icon == key ? Color.white : PlaceIcons.color)
                                    .frame(width: 42, height: 42)
                                    .background(place.icon == key ? PlaceIcons.color : PlaceIcons.color.opacity(0.12), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(PlaceIcons.titleKey(key)))
                            .accessibilityAddTraits(place.icon == key ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(Text(LocalizedStringKey(isNew ? "place.new_title" : "place.edit_title")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.save") { save() }
                }
            }
            .alert("folder.new", isPresented: $addingFolder) {
                TextField("folder.name_hint", text: $newFolder)
                Button("common.cancel", role: .cancel) { newFolder = "" }
                Button("common.ok") {
                    let clean = SavedPlace.cleanName(newFolder)
                    newFolder = clean
                    if !clean.isEmpty { place.folder = clean }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        var result = place
        if SavedPlace.cleanName(result.name).isEmpty {
            result.name = String(localized: "place.default_name \(model.places.places.count + 1)")
        }
        model.editPlaces { $0.upsert(result) }
        dismiss()
        // La ficha abierta pasa a ser la de la ubicación guardada.
        if let stored = model.savedPlace(id: result.id) { model.sheet = .point(MapPoint(saved: stored)) }
    }
}
