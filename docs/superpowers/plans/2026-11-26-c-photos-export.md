# C · Ortak albüm ↔ Fotoğraflar — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ortak albüm fotoları Fotoğraflar'a kaydedilebilsin, istenen albüme eklenebilsin; gezi bazında "Gezzy · <Gezi>" albümüne otomatik aynalansın.

**Architecture:** Hangi fotonun nasıl aktarılacağı (mevcut varlık mı, dosyadan yeni varlık mı) ve aynalanacaklar farkı saf kod (`GezzyKit/AlbumMirror.swift`). PhotoKit işleri tek bir `PhotosExporter` (`Gezzy/Store`), tercihler `AlbumMirrorPrefs`. Arayüz: albüm kartında seçim modu ve ayna anahtarı, görüntüleyicide kaydet/albüme ekle, albüm seçici sayfası.

**Tech Stack:** Swift (5 dil modu), SwiftUI, PhotoKit (`PHPhotoLibrary`, `PHAssetCreationRequest`, `PHAssetCollectionChangeRequest`), XCTest.

Spec: `docs/superpowers/specs/2026-11-26-trip-feedback-memories-upload-design.md` § C.

## Global Constraints

- iOS 17.0; metinler Türkçe.
- Gezzy hiçbir zaman Fotoğraflar'dan varlık ya da albüm **silmez**.
- Kendi fotomun arşivde karşılığı varsa kopya oluşturulmaz (mevcut `PHAsset` eklenir).
- Ayna varsayılan kapalı; tercihler cihazda (`UserDefaults`), Trip'e yazılmaz.
- Ayna albüm adı: `Gezzy · <Gezi adı>`.
- Testler: `swift test --package-path ios/Packages/GezzyKit`. Derleme:
  `cd ios && xcodegen generate && xcodebuild -project Gezzy.xcodeproj -scheme Gezzy -destination 'generic/platform=iOS Simulator' build -quiet`.
- Commit sonu: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 1: Saf kurallar — `AlbumMirror`

**Files:**
- Create: `ios/Packages/GezzyKit/Sources/GezzyKit/AlbumMirror.swift`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/AlbumMirrorTests.swift`

**Interfaces:**
- Produces:
  - `AlbumMirror.Source: Equatable, Sendable { case existingAsset(localIdentifier: String), file(name: String) }`
  - `AlbumMirror.source(for: AlbumPhoto, me: UUID, localIDBySourceKey: [String: String]) -> Source`
  - `AlbumMirror.pending(visible: [AlbumPhoto], mirrored: Set<UUID>, hasFile: (String) -> Bool) -> [AlbumPhoto]`
  - `AlbumMirror.albumTitle(tripName: String) -> String`

- [ ] **Step 1: Failing tests**

```swift
import XCTest
@testable import GezzyKit

final class AlbumMirrorTests: XCTestCase {
    let me = UUID(), other = UUID()

    func photo(_ owner: UUID, _ key: String) -> AlbumPhoto {
        AlbumPhoto(ownerID: owner, fileName: "\(key).jpg", takenAt: Date(timeIntervalSince1970: 0), sourceKey: key)
    }

    func testOwnPhotoInLibraryUsesExistingAsset() {
        XCTAssertEqual(AlbumMirror.source(for: photo(me, "k"), me: me, localIDBySourceKey: ["k": "LOCAL/1"]),
                       .existingAsset(localIdentifier: "LOCAL/1"))
    }

    func testOwnPhotoMissingFromLibraryUsesFile() {
        XCTAssertEqual(AlbumMirror.source(for: photo(me, "k"), me: me, localIDBySourceKey: [:]), .file(name: "k.jpg"))
    }

    func testOthersPhotoAlwaysUsesFile() {
        XCTAssertEqual(AlbumMirror.source(for: photo(other, "k"), me: me, localIDBySourceKey: ["k": "LOCAL/1"]),
                       .file(name: "k.jpg"))
    }

    func testPendingSkipsMirroredAndMissingFiles() {
        let a = photo(other, "a"), b = photo(other, "b"), c = photo(me, "c")
        let pending = AlbumMirror.pending(visible: [a, b, c], mirrored: [a.id], hasFile: { $0 != "b.jpg" })
        XCTAssertEqual(pending.map(\.sourceKey), ["c"])
    }

    func testAlbumTitle() {
        XCTAssertEqual(AlbumMirror.albumTitle(tripName: "Kopenhag"), "Gezzy · Kopenhag")
    }
}
```

Not: `pending` kendi fotom için de dosya kontrolü yapar; arşivde varsa dosyası zaten cihazdadır (AlbumSync hazırladı).

- [ ] **Step 2: Run** `--filter AlbumMirrorTests` → FAIL.

- [ ] **Step 3: Implement**

```swift
import Foundation

/// Ortak albüm fotolarını Fotoğraflar'a aktarma kuralları.
public enum AlbumMirror {
    public enum Source: Equatable, Sendable {
        /// Benim fotom ve arşivimde duruyor: kopya oluşturulmaz.
        case existingAsset(localIdentifier: String)
        /// Albüm dosyasından yeni varlık.
        case file(name: String)
    }

    public static func source(for photo: AlbumPhoto, me: UUID, localIDBySourceKey: [String: String]) -> Source {
        if photo.ownerID == me, let local = localIDBySourceKey[photo.sourceKey] {
            return .existingAsset(localIdentifier: local)
        }
        return .file(name: photo.fileName)
    }

    /// Henüz aynalanmamış ve dosyası cihaza inmiş görünür fotolar (sıra korunur).
    public static func pending(visible: [AlbumPhoto], mirrored: Set<UUID>, hasFile: (String) -> Bool) -> [AlbumPhoto] {
        visible.filter { !mirrored.contains($0.id) && hasFile($0.fileName) }
    }

    public static func albumTitle(tripName: String) -> String { "Gezzy · \(tripName)" }
}
```

- [ ] **Step 4: Run** → PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit
git commit -m "Add rules for exporting shared album photos to Photos"
```

---

### Task 2: `PhotosExporter` ve `AlbumMirrorPrefs`

**Files:**
- Create: `ios/Gezzy/Store/PhotosExporter.swift`
- Create: `ios/Gezzy/Store/AlbumMirrorPrefs.swift`
- Modify: `ios/Gezzy/Store/PhotoLibrary.swift` (yeni `localIDsBySourceKey(for:)`)
- Modify: `ios/project.yml:105-106` (izin metinleri)

**Interfaces:**
- Consumes: `AlbumMirror` (Task 1), `CoverImageStore.album.fileURL(named:)`, `PhotoLibrary.albumCandidates(for:)`.
- Produces:
  - `PhotoLibrary.localIDsBySourceKey(for: Trip) async -> [String: String]`
  - `@MainActor @Observable final class AlbumMirrorPrefs { static let shared; func isEnabled(_ trip: UUID) -> Bool; func setEnabled(_ on: Bool, trip: UUID); func albumID(_ trip: UUID) -> String?; func setAlbumID(_ id: String?, trip: UUID); func mirrored(_ trip: UUID) -> Set<UUID>; func markMirrored(_ ids: [UUID], trip: UUID); func remove(trip: UUID); var enabledTrips: [UUID] }`
  - `@MainActor final class PhotosExporter { static let shared; enum Failure: Error { case denied, albumUnavailable }; func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async throws -> Int; func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async throws -> Int; func createAlbum(named: String) async throws -> PHAssetCollection; func userAlbums() -> [PHAssetCollection]; func mirror(_ tripID: UUID, store: TripStore) async; func mirrorAll(store: TripStore) async }`

- [ ] **Step 1: `PhotoLibrary`'ye ekle** (`albumCandidates`'in altına):

```swift
    /// Seyahat günlerindeki kendi fotolarımın özet → arşiv kimliği eşlemesi (yalnızca bu cihazda kullanılır).
    func localIDsBySourceKey(for trip: Trip) async -> [String: String] {
        let candidates = await albumCandidates(for: trip)
        return Dictionary(candidates.map { (SharedAlbum.sourceKey(for: $0.id), $0.id) }, uniquingKeysWith: { a, _ in a })
    }
```

- [ ] **Step 2: `AlbumMirrorPrefs.swift`**

```swift
import Foundation
import Observation

/// Gezi bazında "Fotoğraflar'da albüm" tercihi, oluşturulan albümün kimliği ve aynalanan fotolar. Yalnızca bu cihazda.
@MainActor @Observable
final class AlbumMirrorPrefs {
    static let shared = AlbumMirrorPrefs()

    private struct Entry: Codable {
        var enabled = false
        var albumID: String?
        var mirrored: [UUID] = []
    }

    private static let key = "gezzy.albumMirror.v1"
    private var entries: [UUID: Entry]

    private init() {
        entries = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([UUID: Entry].self, from: $0) } ?? [:]
    }

    var enabledTrips: [UUID] { entries.filter(\.value.enabled).map(\.key) }
    func isEnabled(_ trip: UUID) -> Bool { entries[trip]?.enabled ?? false }
    func albumID(_ trip: UUID) -> String? { entries[trip]?.albumID }
    func mirrored(_ trip: UUID) -> Set<UUID> { Set(entries[trip]?.mirrored ?? []) }

    func setEnabled(_ on: Bool, trip: UUID) { mutate(trip) { $0.enabled = on } }
    func setAlbumID(_ id: String?, trip: UUID) { mutate(trip) { $0.albumID = id } }
    func markMirrored(_ ids: [UUID], trip: UUID) { mutate(trip) { $0.mirrored.append(contentsOf: ids) } }
    func remove(trip: UUID) {
        guard entries.removeValue(forKey: trip) != nil else { return }
        save()
    }

    private func mutate(_ trip: UUID, _ change: (inout Entry) -> Void) {
        var entry = entries[trip] ?? Entry()
        change(&entry)
        entries[trip] = entry
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
```

Seyahat silinince tercih de silinsin: `grep -n "MemoryPrefs.shared.remove" ios/Gezzy` ile bulunan yere `AlbumMirrorPrefs.shared.remove(trip: id)` ekle.

- [ ] **Step 3: `PhotosExporter.swift`**

```swift
import CoreLocation
import Photos
import GezzyKit

/// Ortak albüm fotolarını Fotoğraflar'a kaydeder, albüme ekler ve gezi albümünü aynalar. Hiçbir şey silmez.
@MainActor
final class PhotosExporter {
    static let shared = PhotosExporter()
    enum Failure: Error { case denied, albumUnavailable }

    private var mirroring: Set<UUID> = []

    /// PhotoKit değişiklik bloğundan yer tutucuyu dışarı taşımak için.
    private final class Box<T>: @unchecked Sendable { var value: T? }

    // MARK: İzin

    private func ensureAddAccess() async throws -> Bool {
        let readWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if readWrite == .authorized || readWrite == .limited { return true }
        let add = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard add == .authorized else { throw Failure.denied }
        return false   // yalnızca ekleme izni: mevcut varlıklara erişilemez
    }

    private func ensureReadWrite() async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { throw Failure.denied }
    }

    // MARK: Kaydet / ekle

    /// Arşive kaydeder; kendi fotom arşivde zaten varsa yeni kopya oluşturmaz. Kaydedilen (ya da zaten olan) sayıyı döner.
    func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async throws -> Int {
        let canRead = try await ensureAddAccess()
        let map = canRead ? await PhotoLibrary.shared.localIDsBySourceKey(for: trip) : [:]
        return try await write(photos, me: store.me.id, map: map, into: nil)
    }

    func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async throws -> Int {
        try await ensureReadWrite()
        let map = await PhotoLibrary.shared.localIDsBySourceKey(for: trip)
        return try await write(photos, me: store.me.id, map: map, into: album)
    }

    private func write(_ photos: [AlbumPhoto], me: UUID, map: [String: String], into album: PHAssetCollection?) async throws -> Int {
        var existingIDs: [String] = []
        var files: [(URL, AlbumPhoto)] = []
        for photo in photos {
            switch AlbumMirror.source(for: photo, me: me, localIDBySourceKey: map) {
            case let .existingAsset(id): existingIDs.append(id)
            case let .file(name):
                if let url = CoverImageStore.album.fileURL(named: name) { files.append((url, photo)) }
            }
        }
        let existing = PHAsset.fetchAssets(withLocalIdentifiers: existingIDs, options: nil)
        let fileItems = files.map { (url: $0.0, date: $0.1.takenAt, coordinate: $0.1.coordinate) }
        try await PHPhotoLibrary.shared().performChanges {
            var placeholders: [PHObjectPlaceholder] = []
            for item in fileItems {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: item.url, options: nil)
                request.creationDate = item.date
                if let c = item.coordinate { request.location = CLLocation(latitude: c.latitude, longitude: c.longitude) }
                if let placeholder = request.placeholderForCreatedAsset { placeholders.append(placeholder) }
            }
            if let album, let change = PHAssetCollectionChangeRequest(for: album) {
                change.addAssets(existing)
                change.addAssets(placeholders as NSArray)
            }
        }
        return existing.count + fileItems.count
    }

    // MARK: Albümler

    func createAlbum(named title: String) async throws -> PHAssetCollection {
        try await ensureReadWrite()
        let box = Box<String>()
        try await PHPhotoLibrary.shared().performChanges {
            box.value = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.value,
              let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
        else { throw Failure.albumUnavailable }
        return album
    }

    /// Fotoğraf eklenebilen kullanıcı albümleri, ada göre.
    func userAlbums() -> [PHAssetCollection] {
        var result: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { collection, _, _ in
                if collection.canPerform(.addContent) { result.append(collection) }
            }
        return result.sorted { ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending }
    }

    // MARK: Ayna

    /// Gezi albümünü bulur ya da (kullanıcı sildiyse yeniden) oluşturur, eksik fotoları ekler.
    func mirror(_ tripID: UUID, store: TripStore) async {
        let prefs = AlbumMirrorPrefs.shared
        guard prefs.isEnabled(tripID), let trip = store.trip(tripID), SharedAlbum.canView(store.me.id, in: trip),
              !mirroring.contains(tripID) else { return }
        mirroring.insert(tripID)
        defer { mirroring.remove(tripID) }
        do {
            var album = prefs.albumID(tripID).flatMap {
                PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject
            }
            if album == nil {
                let created = try await createAlbum(named: AlbumMirror.albumTitle(tripName: trip.name))
                // Yeni albüm: önceki aynalama kaydı geçersiz (kullanıcı eski albümü silmiş olabilir).
                prefs.remove(trip: tripID)
                prefs.setEnabled(true, trip: tripID)
                prefs.setAlbumID(created.localIdentifier, trip: tripID)
                album = created
            }
            guard let album else { return }
            let pending = AlbumMirror.pending(visible: SharedAlbum.visiblePhotos(in: trip), mirrored: prefs.mirrored(tripID),
                                              hasFile: { CoverImageStore.album.fileURL(named: $0) != nil })
            guard !pending.isEmpty else { return }
            for chunk in stride(from: 0, to: pending.count, by: 24).map({ Array(pending[$0..<min($0 + 24, pending.count)]) }) {
                _ = try await add(chunk, to: album, trip: trip, store: store)
                prefs.markMirrored(chunk.map(\.id), trip: tripID)
            }
        } catch {
            print("PhotosExporter: ayna başarısız (\(error))")
        }
    }

    func mirrorAll(store: TripStore) async {
        for id in AlbumMirrorPrefs.shared.enabledTrips { await mirror(id, store: store) }
    }
}
```

`CoverImageStore.fileURL(named:)` dosya yoksa `nil` döner (`CoverImageStore.swift:131`); `hasFile` buna dayanır.

- [ ] **Step 4: İzin metinleri** (`project.yml` 105-106; aynı anahtarlar 44-47 civarında başka target'ta da varsa ikisini de):

```yaml
        INFOPLIST_KEY_NSPhotoLibraryUsageDescription: "Seyahat tarihlerindeki fotoğraflarını anlara ayırıp haritada göstermek ve ortak albümü Fotoğraflar'da bir albüme eklemek için fotoğraf arşivini kullanır."
        INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription: "Paylaşım kartını ve ortak albüm fotoğraflarını Fotoğraflar'a kaydetmek için."
```

- [ ] **Step 5: Derle** → BUILD SUCCEEDED.

- [ ] **Step 6: Commit**

```bash
git add ios/Gezzy/Store ios/project.yml
git commit -m "Add Photos exporter for saving and mirroring shared album photos"
```

---

### Task 3: Arayüz — seçim modu, görüntüleyici menüsü, albüm seçici, ayna anahtarı

**Files:**
- Create: `ios/Gezzy/Features/Memories/AlbumPickerSheet.swift`
- Modify: `ios/Gezzy/Features/Memories/SharedAlbumViews.swift` (`SharedAlbumCard`, `PhotoViewer.actionBar`)
- Modify: `ios/Gezzy/App/GezzyApp.swift` (`.active` → `mirrorAll`)

**Interfaces:**
- Consumes: `PhotosExporter`, `AlbumMirrorPrefs` (Task 2).
- Produces: `AlbumPickerSheet(onPick: (PHAssetCollection) -> Void)`; `AlbumExportActions` (yardımcı).

- [ ] **Step 1: `AlbumPickerSheet.swift`**

```swift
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
```


- [ ] **Step 2: Ortak işlem yardımcısı** (`SharedAlbumViews.swift` sonuna):

```swift
/// Kaydet / albüme ekle işlemlerinin sonuç metni.
@MainActor
enum AlbumExportActions {
    static func save(_ photos: [AlbumPhoto], trip: Trip, store: TripStore) async -> String {
        do {
            let count = try await PhotosExporter.shared.save(photos, trip: trip, store: store)
            return message(saved: count, total: photos.count, verb: String(localized: "kaydedildi"))
        } catch {
            return String(localized: "Kaydedilemedi. Ayarlar'dan Fotoğraflar erişimini aç.")
        }
    }

    static func add(_ photos: [AlbumPhoto], to album: PHAssetCollection, trip: Trip, store: TripStore) async -> String {
        do {
            let count = try await PhotosExporter.shared.add(photos, to: album, trip: trip, store: store)
            return message(saved: count, total: photos.count, verb: String(localized: "albüme eklendi"))
        } catch {
            return String(localized: "Albüme eklenemedi. Ayarlar'dan Fotoğraflar erişimini aç.")
        }
    }

    private static func message(saved: Int, total: Int, verb: String) -> String {
        saved == total
            ? String(localized: "\(saved) fotoğraf \(verb)")
            : String(localized: "\(saved) fotoğraf \(verb), \(total - saved) fotoğraf aktarılamadı")
    }
}
```

Dosyanın başına `import Photos` ekle.

- [ ] **Step 3: `SharedAlbumCard` — state ve menü.** Yeni state'ler:

```swift
    @State private var isSelecting = false
    @State private var selected: Set<UUID> = []
    @State private var pickerPhotos: [AlbumPhoto]?
    @State private var exportMessage: String?
    private var mirror: AlbumMirrorPrefs { .shared }
```

Başlıktaki `Menu` içine (`Paylaşımı kapat`'tan önce, `SharedAlbum.isActive(trip)` iken):

```swift
                        Toggle(isOn: Binding(
                            get: { mirror.isEnabled(trip.id) },
                            set: { on in
                                mirror.setEnabled(on, trip: trip.id)
                                if on { Task { await PhotosExporter.shared.mirror(trip.id, store: store) } }
                            })) {
                            Label("Fotoğraflar'da albüm", systemImage: "photo.on.rectangle")
                        }
                        Button(isSelecting ? "Seçimi bitir" : "Seç", systemImage: "checkmark.circle") {
                            withAnimation { isSelecting.toggle(); selected = [] }
                        }
                        Button("Tümünü Fotoğraflar'a kaydet", systemImage: "square.and.arrow.down") {
                            export(SharedAlbum.visiblePhotos(in: trip))
                        }
                        Divider()
```

- [ ] **Step 4: Izgara seçim modu.** `activeAlbum` içindeki `ForEach` hücresinin `Button` eylemi:

```swift
                    Button {
                        if isSelecting {
                            if selected.contains(photo.id) { selected.remove(photo.id) } else { selected.insert(photo.id) }
                        } else {
                            viewer = PhotoViewerContext(items: photos.map { .album($0.fileName) }, index: index)
                        }
                    } label: {
                        AlbumThumb(fileName: photo.fileName, side: 96)
                            .overlay(alignment: .bottomTrailing) { /* mevcut avatar */ }
                            .overlay(alignment: .topTrailing) {
                                if isSelecting {
                                    Image(systemName: selected.contains(photo.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white, selected.contains(photo.id) ? tint : .black.opacity(0.3))
                                        .padding(5)
                                }
                            }
                    }
                    .accessibilityAddTraits(isSelecting && selected.contains(photo.id) ? .isSelected : [])
```

`contextMenu`'ye (herkes için) ekle:

```swift
                        Button("Fotoğraflar'a kaydet", systemImage: "square.and.arrow.down") { export([photo]) }
                        Button("Albüme ekle…", systemImage: "rectangle.stack.badge.plus") { pickerPhotos = [photo] }
```

Izgaranın altına:

```swift
        if isSelecting {
            let chosen = all.filter { selected.contains($0.id) }
            HStack(spacing: 10) {
                Text("\(chosen.count) seçili").font(.caption.monospacedDigit()).foregroundStyle(Color.ink2)
                Spacer()
                Button("Kaydet") { export(chosen) }.disabled(chosen.isEmpty)
                Button("Albüme ekle…") { pickerPhotos = chosen }.disabled(chosen.isEmpty)
            }
            .font(.system(.subheadline, weight: .semibold))
            .foregroundStyle(tintText)
        }
        if let exportMessage {
            Label(exportMessage, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Color.ink2)
                .transition(.opacity)
        }
```

Kart gövdesine (`.tray()` sonrası) ve yardımcılar:

```swift
        .sheet(isPresented: Binding(get: { pickerPhotos != nil }, set: { if !$0 { pickerPhotos = nil } })) {
            AlbumPickerSheet(suggestedName: trip.name) { album in
                guard let photos = pickerPhotos else { return }
                Task { show(await AlbumExportActions.add(photos, to: album, trip: trip, store: store)) }
            }
        }
        .task(id: "\(trip.id)-\(SharedAlbum.visiblePhotos(in: trip).count)-\(mirror.isEnabled(trip.id))") {
            await PhotosExporter.shared.mirror(trip.id, store: store)
        }
```

```swift
    private func export(_ photos: [AlbumPhoto]) {
        Task { show(await AlbumExportActions.save(photos, trip: trip, store: store)) }
    }

    private func show(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
        withAnimation { exportMessage = message; isSelecting = false; selected = [] }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { if exportMessage == message { exportMessage = nil } }
        }
    }
```

`PhotoViewer` açılışı: `PhotoViewer(items: context.items, index: context.index, tripID: trip.id)` (görüntüleyicide albüm menüsü için).

- [ ] **Step 5: `PhotoViewer.actionBar` albüm dalı.** Mevcut `if let tripID, …, case let .library(id)` bloğunun `else if` dalı olarak:

```swift
        } else if let tripID, items.indices.contains(index), case let .album(name) = items[index],
                  let trip = store.trip(tripID), let photo = trip.albumPhotos?.first(where: { $0.fileName == name }) {
            VStack(spacing: 10) {
                if let toast { toastLabel(toast) }
                HStack(spacing: 28) {
                    barButton("square.and.arrow.down", "Fotoğraflar'a kaydet") {
                        Task { flash(await AlbumExportActions.save([photo], trip: trip, store: store)) }
                    }
                    barButton("rectangle.stack.badge.plus", "Albüme ekle") { pickerPhoto = photo }
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
                .background(.black.opacity(0.45), in: Capsule())
            }
            .padding(.bottom, 24)
            .sheet(item: $pickerPhoto) { photo in
                AlbumPickerSheet(suggestedName: trip.name) { album in
                    Task { flash(await AlbumExportActions.add([photo], to: album, trip: trip, store: store)) }
                }
            }
        }
```

Ekle: `@State private var pickerPhoto: AlbumPhoto?`; mevcut toast `Text` görünümünü `toastLabel(_:)` olarak çıkar (iki dal da kullansın); `setCover` içindeki göster-bekle-gizle kısmını `flash(_ text: String)` olarak çıkar:

```swift
    private func flash(_ text: String) {
        toastTask?.cancel()
        toastTask = Task {
            UIAccessibility.post(notification: .announcement, argument: text)
            withAnimation { toast = text }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation { toast = nil }
        }
    }
```

(`AlbumPhoto` `Identifiable` — `sheet(item:)` için yeterli.)

- [ ] **Step 6: Uygulama ön plana gelince ayna** (`GezzyApp` `.active` dalına): `Task { await PhotosExporter.shared.mirrorAll(store: store) }`.

- [ ] **Step 7: Derle** → BUILD SUCCEEDED; `swift test` → PASS.

- [ ] **Step 8: Cihazda elle doğrula** (simülatörde iki iCloud hesabı zor; tek hesapla albüme kendi fotoğrafların düşer — yeterli):
  1. Albüm kartı ⋯ → "Fotoğraflar'da albüm" aç → Fotoğraflar'da "Gezzy · <Gezi>" albümü, fotolar **kopyasız** (Tüm Fotoğraflar'da çift yok).
  2. Albümü Fotoğraflar'dan sil → Gezzy'ye dön → albüm yeniden oluşur.
  3. Seç → 2 foto → Kaydet → "2 fotoğraf kaydedildi"; Albüme ekle… → yeni albüm adı → Fotoğraflar'da görünür.
  4. Görüntüleyicide albüm fotosu → kaydet / albüme ekle.
  5. Ayarlar'dan Fotoğraflar erişimini "Hiçbiri" yap → Kaydet → izin uyarısı.
  6. Gezzy'de fotoyu albümden çıkar → Fotoğraflar'daki kopya durur.

- [ ] **Step 9: Commit**

```bash
git add ios/Gezzy
git commit -m "Save shared album photos to Photos, add them to albums and mirror trip albums"
```
