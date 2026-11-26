import Photos
import SwiftUI

/// Fotoğrafların ekleneceği albüm: yeni albüm ya da mevcut kullanıcı albümleri.
/// Sınırlı ya da kapalı erişimde albümler kullanılamaz; liste yerine Ayarlar'a yönlendiren uyarı gösterilir.
struct AlbumPickerSheet: View {
    let suggestedName: String
    let onPick: (PHAssetCollection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [PHAssetCollection] = []
    @State private var access: PHAuthorizationStatus?
    @State private var isNaming = false
    @State private var newName = ""
    @State private var error: AlbumExportOutcome?

    var body: some View {
        NavigationStack {
            List {
                switch access {
                case nil:
                    ProgressView()
                case .authorized?:
                    Button {
                        newName = suggestedName
                        isNaming = true
                    } label: {
                        Label("Yeni albüm", systemImage: "plus.rectangle.on.folder")
                    }
                    Section("Albümlerin") {
                        if albums.isEmpty {
                            Text("Henüz albümün yok.").font(.caption).foregroundStyle(Color.ink3)
                        }
                        ForEach(albums, id: \.localIdentifier) { album in
                            Button(album.localizedTitle ?? String(localized: "Adsız albüm")) { finish(album) }
                        }
                    }
                case .limited?:
                    PhotosAccessWarning(text: AlbumExportActions.failure(PhotosExporter.Failure.limitedAccess).text)
                default:
                    PhotosAccessWarning(text: AlbumExportActions.failure(PhotosExporter.Failure.denied).text)
                }
                // Erişim uyarısı zaten gösteriliyorsa ikinciyi gösterme.
                if let error, !(error.needsSettings && access != .authorized) {
                    if error.needsSettings {
                        PhotosAccessWarning(text: error.text)
                    } else {
                        Text(error.text).font(.caption).foregroundStyle(Color.ink2)
                    }
                }
            }
            .navigationTitle("Albüme ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            .alert("Yeni albüm", isPresented: $isNaming) {
                TextField("Albüm adı", text: $newName)
                Button("Oluştur") { Task { await create() } }
                Button("Vazgeç", role: .cancel) {}
            }
            .task { await load() }
        }
        .presentationDetents([.medium, .large])
    }

    private func load() async {
        let library = PhotoLibrary.shared
        library.refreshStatus()
        if library.status == .notDetermined { await library.requestAccess() }
        access = library.status
        albums = PhotosExporter.shared.userAlbums()
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            finish(try await PhotosExporter.shared.createAlbum(named: name))
        } catch {
            self.error = AlbumExportActions.failure(error)
            access = PhotoLibrary.shared.status
        }
    }

    private func finish(_ album: PHAssetCollection) {
        onPick(album)
        dismiss()
    }
}
