import SwiftUI
import UniformTypeIdentifiers
import ZazaCore

/// Las ubicaciones guardadas: sueltas y por carpetas, con búsqueda, importar y exportar.
struct PlacesList: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var editing: SavedPlace?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportDocument = PlacesDocument(data: Data())
    @State private var importResult: ImportSummary?
    @State private var renaming: String?
    @State private var folderName = ""
    @State private var creatingFolder = false
    @State private var deletingFolder: String?
    @State private var collapsed = Set<String>()

    struct ImportSummary: Identifiable {
        let id = UUID()
        let added: Int
        let outside: Int
        let duplicates: Int
        let ids: Set<String>
        let folders: [String]
        let failed: Bool
    }

    var body: some View {
        List {
            if model.places.places.isEmpty && model.places.folders.isEmpty {
                ContentUnavailableView {
                    Label("places.empty.title", systemImage: "bookmark")
                } description: {
                    Text("places.empty")
                } actions: {
                    Button("place.save_here") { saveCurrentLocation() }
                        .buttonStyle(.bordered)
                        .disabled(model.location.coordinate == nil)
                }
            } else if !query.isEmpty {
                ForEach(model.places.search(query)) { place in row(place) }
            } else {
                ForEach(model.places.byFolder(includeEmpty: true)) { group in
                    if group.folder.isEmpty {
                        Section {
                            ForEach(group.places) { place in row(place) }
                                .onMove { offsets, destination in model.editPlaces { $0.move(inFolder: "", from: offsets, to: destination) } }
                        }
                    } else {
                        Section {
                            if !collapsed.contains(group.folder) {
                                ForEach(group.places) { place in row(place) }
                                    .onMove { offsets, destination in model.editPlaces { $0.move(inFolder: group.folder, from: offsets, to: destination) } }
                                if group.places.isEmpty {
                                    Text("folder.empty").font(.footnote).foregroundStyle(Color.textSecondary)
                                }
                            }
                        } header: {
                            folderHeader(group.folder, count: group.places.count)
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: Text("places.search_hint"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        saveCurrentLocation()
                    } label: {
                        Label("place.save_here", systemImage: "location")
                    }
                    .disabled(model.location.coordinate == nil)
                    Button {
                        folderName = ""
                        creatingFolder = true
                    } label: {
                        Label("folder.new", systemImage: "folder.badge.plus")
                    }
                    Divider()
                    Button {
                        importing = true
                    } label: {
                        Label("places.import", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        exportDocument = PlacesDocument(data: PlaceExport.kmz(model.places))
                        exporting = true
                    } label: {
                        Label("places.export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(model.places.places.isEmpty)
                } label: {
                    Image(systemName: "plus.circle")
                }
                .accessibilityLabel(Text("places.more"))
            }
        }
        .sheet(item: $editing) { place in
            PlaceEditor(place: place, isNew: model.savedPlace(id: place.id) == nil)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: PlacesDocument.readableTypes) { result in
            handleImport(result)
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: PlacesDocument.kmz, defaultFilename: "ZazaMoving") { _ in }
        .alert(item: $importResult) { summary in
            if summary.failed {
                return Alert(title: Text("import.failed"), dismissButton: .default(Text("common.ok")))
            }
            return Alert(
                title: Text("import.done \(summary.added)"),
                message: Text("import.detail \(summary.duplicates) \(summary.outside)"),
                primaryButton: .default(Text("common.ok")),
                secondaryButton: .destructive(Text("import.undo")) {
                    model.editPlaces { $0.undoImport(ids: summary.ids, createdFolders: summary.folders) }
                }
            )
        }
        .alert("folder.new", isPresented: $creatingFolder) {
            TextField("folder.name_hint", text: $folderName)
            Button("common.cancel", role: .cancel) {}
            Button("common.ok") { model.editPlaces { $0.addFolder(folderName) } }
        }
        .alert("folder.rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("folder.name_hint", text: $folderName)
            Button("common.cancel", role: .cancel) {}
            Button("common.ok") {
                if let old = renaming { model.editPlaces { $0.renameFolder(old, to: folderName) } }
            }
        }
        .confirmationDialog(
            Text("folder.delete_title \(deletingFolder ?? "")"),
            isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } }),
            titleVisibility: .visible
        ) {
            Button("folder.delete_keep") {
                if let name = deletingFolder { model.editPlaces { $0.deleteFolder(name, withPlaces: false) } }
            }
            Button("folder.delete_all", role: .destructive) {
                if let name = deletingFolder { model.editPlaces { $0.deleteFolder(name, withPlaces: true) } }
            }
        }
    }

    private func row(_ place: SavedPlace) -> some View {
        Button {
            model.show(MapPoint(saved: place), zoom: max(place.zoom, 16))
        } label: {
            let distance = model.location.coordinate.map { formatDistance($0.distance(to: place.position)) }
            PlaceRow(icon: PlaceIcons.symbol(place.icon), tint: PlaceIcons.color, name: place.name,
                     detail: [place.address.isEmpty ? nil : place.address, distance].compactMap { $0 }.joined(separator: " · "))
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                model.editPlaces { $0.remove(id: place.id) }
            } label: {
                Label("place.delete", systemImage: "trash")
            }
            Button {
                editing = place
            } label: {
                Label("place.edit", systemImage: "pencil")
            }
            .tint(.orange)
        }
        .swipeActions(edge: .leading) {
            Button {
                model.directions(to: MapPoint(saved: place))
            } label: {
                Label("place.directions_short", systemImage: "arrow.triangle.turn.up.right.diamond")
            }
            .tint(.blue)
        }
    }

    private func folderHeader(_ name: String, count: Int) -> some View {
        HStack {
            Button {
                if collapsed.contains(name) { collapsed.remove(name) } else { collapsed.insert(name) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: collapsed.contains(name) ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.bold))
                    Image(systemName: PlaceIcons.symbol(model.places.folder(named: name)?.icon ?? "folder"))
                    Text(name)
                    Text(verbatim: "\(count)").foregroundStyle(Color.textSecondary)
                }
            }
            .buttonStyle(.plain)
            Spacer()
            Menu {
                Button("folder.rename") {
                    folderName = name
                    renaming = name
                }
                Menu("folder.icon") {
                    ForEach(PlaceIcons.choices, id: \.self) { key in
                        Button {
                            model.editPlaces { $0.setFolderIcon(name, icon: key) }
                        } label: {
                            Label(PlaceIcons.titleKey(key), systemImage: PlaceIcons.symbol(key))
                        }
                    }
                }
                Button("folder.export") {
                    var book = PlaceBook()
                    book.places = model.places.places.filter { $0.folder == name }
                    exportDocument = PlacesDocument(data: PlaceExport.kmz(book))
                    exporting = true
                }
                Button("folder.delete", role: .destructive) { deletingFolder = name }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        .textCase(nil)
    }

    private func saveCurrentLocation() {
        guard let here = model.location.coordinate else { return }
        editing = SavedPlace(name: "", position: here, zoom: 17)
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let imported = PlaceFiles.read(data, fileName: url.lastPathComponent) else {
            importResult = ImportSummary(added: 0, outside: 0, duplicates: 0, ids: [], folders: [], failed: true)
            return
        }
        let plan = PlaceImport.plan(imported, existing: model.places, unnamed: String(localized: "place.unnamed"))
        let (ids, folders) = model.importPlaces(plan)
        importResult = ImportSummary(added: plan.places.count, outside: plan.outside, duplicates: plan.duplicates, ids: ids, folders: folders, failed: false)
    }
}

/// Fichero de ubicaciones para importar (GPX, KML, KMZ) y exportar (KMZ).
struct PlacesDocument: FileDocument {
    static let kmz = UTType(filenameExtension: "kmz") ?? .zip
    static let kml = UTType(filenameExtension: "kml") ?? .xml
    static let gpx = UTType(filenameExtension: "gpx") ?? .xml
    static var readableContentTypes: [UTType] { readableTypes }
    static let readableTypes: [UTType] = [kmz, kml, gpx, .xml, .zip]

    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
