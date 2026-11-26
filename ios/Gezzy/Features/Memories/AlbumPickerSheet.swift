import Photos
import SwiftUI

/// Fotoğrafların ekleneceği albüm: yeni albüm ya da mevcut kullanıcı albümleri.
struct AlbumPickerSheet: View {
    let suggestedName: String
    let onPick: (PHAssetCollection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var albums: [PHAssetCollection] = []
    @State private var isNaming = false
    @State private var newName = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Button {
                    newName = suggestedName
                    isNaming = true
                } label: {
                    Label("Yeni albüm", systemImage: "plus.rectangle.on.folder")
                }
                Section("Albümlerin") {
                    if albums.isEmpty {
                        Text("Albüm bulunamadı. Sınırlı erişimde albümler listelenmeyebilir.")
                            .font(.caption).foregroundStyle(Color.ink3)
                    }
                    ForEach(albums, id: \.localIdentifier) { album in
                        Button(album.localizedTitle ?? String(localized: "Adsız albüm")) { finish(album) }
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(Color.ink2) }
            }
            .navigationTitle("Albüme ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            .alert("Yeni albüm", isPresented: $isNaming) {
                TextField("Albüm adı", text: $newName)
                Button("Oluştur") { Task { await create() } }
                Button("Vazgeç", role: .cancel) {}
            }
            .task { albums = PhotosExporter.shared.userAlbums() }
        }
        .presentationDetents([.medium, .large])
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        do {
            finish(try await PhotosExporter.shared.createAlbum(named: name))
        } catch {
            self.error = String(localized: "Albüm oluşturulamadı. Ayarlar'dan Fotoğraflar erişimini kontrol et.")
        }
    }

    private func finish(_ album: PHAssetCollection) {
        onPick(album)
        dismiss()
    }
}
