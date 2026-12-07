# D · Yükleme ayarları ve arka planda yükleme — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ortak albüm yüklemesi kullanıcının ağ (Wi-Fi / Wi-Fi+hücresel, gezi bazında) ve kalite (Optimize / Orijinal) seçimine uysun, uygulama arka plandayken de sürsün.

**Architecture:** Politika çözümü ve bekleyen dosya seçimi saf kod (`GezzyKit/UploadPolicy.swift`). Albüm dosyaları `CloudSync.save`'den ayrılıp yeni `AlbumUploader`'a geçer: `CKModifyRecordsOperation` + `allowsCellularAccess` + `isLongLived`. Hazırlama `beginBackgroundTask` ile korunur, gezi sırasında `BGProcessingTask` yeni fotoları tarar, iOS 26'da `BGContinuedProcessingTask` ilk büyük partiyi taşır.

**Tech Stack:** Swift (5 dil modu), SwiftUI, CloudKit, Network (`NWPathMonitor`), BackgroundTasks, PhotoKit, XCTest.

Spec: `docs/superpowers/specs/2026-11-26-trip-feedback-memories-upload-design.md` § D.

## Global Constraints

- iOS 17.0; iOS 26 API'leri `if #available(iOS 26, *)` arkasında.
- Varsayılanlar: ağ **Yalnızca Wi-Fi**, kalite **Optimize (2048 px JPEG)**. Gezi bazında yalnızca ağ seçilir.
- Seyahat kaydı (`AlbumPhoto` meta verisi dahil) her ağda gitmeye devam eder; yalnızca albüm dosyaları politikaya uyar.
- Yüklenmiş dosyalar yeniden yüklenmez; kalite değişikliği yalnızca henüz hazırlanmamış fotoları etkiler.
- CloudKit şeması değişmez (aynı `Photo` kaydı, `album-<fileName>` adı, seyahat kaydına `parent`).
- BG görev kimlikleri: `com.omeraydemir.gezzy.album-sync` (processing), `com.omeraydemir.gezzy.album-prepare.*` (iOS 26 continued).
- Testler: `swift test --package-path ios/Packages/GezzyKit`. Derleme:
  `cd ios && xcodegen generate && xcodebuild -project Gezzy.xcodeproj -scheme Gezzy -destination 'generic/platform=iOS Simulator' build -quiet`.
- `ios/Gezzy.xcodeproj` git'te yok (xcodegen üretir); commit'e eklenmez.
- Commit sonu: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

---

### Task 1: Saf kurallar — `UploadPolicy` ve `AlbumUploadQueue`

**Files:**
- Create: `ios/Packages/GezzyKit/Sources/GezzyKit/UploadPolicy.swift`
- Test: `ios/Packages/GezzyKit/Tests/GezzyKitTests/UploadPolicyTests.swift`

**Interfaces:**
- Produces:
  - `public enum UploadNetwork: String, Codable, CaseIterable, Sendable { case wifiOnly, wifiAndCellular }` (+ `allowsCellular: Bool`)
  - `public enum UploadQuality: String, Codable, CaseIterable, Sendable { case optimized, original }`
  - `UploadPolicy.network(global: UploadNetwork, override: UploadNetwork?) -> UploadNetwork`
  - `UploadPolicy.canStart(_ network: UploadNetwork, onWiFi: Bool, hasNetwork: Bool) -> Bool`
  - `AlbumUploadQueue.recordName(for fileName: String) -> String` (`"album-<fileName>"`), `fileName(fromRecordName:) -> String?`
  - `AlbumUploadQueue.pending(_ photos: [AlbumPhoto], me: UUID, uploaded: Set<String>, inFlight: Set<String>) -> [AlbumPhoto]`
  - `AlbumUploadQueue.isScanWindow(start: Date, end: Date, now: Date, calendar: Calendar) -> Bool` (başlangıç gününden bitişten 7 gün sonrasına kadar)

- [ ] **Step 1: Failing tests**

```swift
import XCTest
@testable import GezzyKit

final class UploadPolicyTests: XCTestCase {
    func testTripOverrideWins() {
        XCTAssertEqual(UploadPolicy.network(global: .wifiOnly, override: nil), .wifiOnly)
        XCTAssertEqual(UploadPolicy.network(global: .wifiOnly, override: .wifiAndCellular), .wifiAndCellular)
        XCTAssertEqual(UploadPolicy.network(global: .wifiAndCellular, override: .wifiOnly), .wifiOnly)
    }

    func testCanStart() {
        XCTAssertTrue(UploadPolicy.canStart(.wifiOnly, onWiFi: true, hasNetwork: true))
        XCTAssertFalse(UploadPolicy.canStart(.wifiOnly, onWiFi: false, hasNetwork: true))
        XCTAssertTrue(UploadPolicy.canStart(.wifiAndCellular, onWiFi: false, hasNetwork: true))
        XCTAssertFalse(UploadPolicy.canStart(.wifiAndCellular, onWiFi: false, hasNetwork: false))
        XCTAssertTrue(UploadNetwork.wifiAndCellular.allowsCellular)
        XCTAssertFalse(UploadNetwork.wifiOnly.allowsCellular)
    }

    func testRecordNameRoundTrip() {
        XCTAssertEqual(AlbumUploadQueue.recordName(for: "a.jpg"), "album-a.jpg")
        XCTAssertEqual(AlbumUploadQueue.fileName(fromRecordName: "album-a.jpg"), "a.jpg")
        XCTAssertNil(AlbumUploadQueue.fileName(fromRecordName: "receipt-a.jpg"))
    }

    func testPendingOnlyMineNotUploadedNotInFlight() {
        let me = UUID(), other = UUID()
        let photos = ["a", "b", "c", "d"].map { key in
            AlbumPhoto(ownerID: key == "d" ? other : me, fileName: "\(key).jpg", takenAt: .now, sourceKey: key)
        }
        let pending = AlbumUploadQueue.pending(photos, me: me, uploaded: ["album-a.jpg"], inFlight: ["album-b.jpg"])
        XCTAssertEqual(pending.map(\.fileName), ["c.jpg"])
    }

    func testScanWindow() {
        let cal = TestCalendar.calendar
        let start = TestCalendar.date(2026, 11, 19), end = TestCalendar.date(2026, 11, 22)
        XCTAssertFalse(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 18), calendar: cal))
        XCTAssertTrue(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 19, 1), calendar: cal))
        XCTAssertTrue(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 29, 23), calendar: cal))
        XCTAssertFalse(AlbumUploadQueue.isScanWindow(start: start, end: end, now: TestCalendar.date(2026, 11, 30, 1), calendar: cal))
    }
}
```

- [ ] **Step 2: Run** `--filter UploadPolicyTests` → FAIL.

- [ ] **Step 3: Implement**

```swift
import Foundation

public enum UploadNetwork: String, Codable, CaseIterable, Sendable {
    case wifiOnly, wifiAndCellular
    public var allowsCellular: Bool { self == .wifiAndCellular }
}

public enum UploadQuality: String, Codable, CaseIterable, Sendable {
    /// 2048 px JPEG.
    case optimized
    /// Özgün dosya (HEIC/JPEG).
    case original
}

/// Ortak albüm yükleme politikası: gezi seçimi genel seçimi geçersiz kılar.
public enum UploadPolicy {
    public static func network(global: UploadNetwork, override: UploadNetwork?) -> UploadNetwork { override ?? global }

    public static func canStart(_ network: UploadNetwork, onWiFi: Bool, hasNetwork: Bool) -> Bool {
        hasNetwork && (onWiFi || network.allowsCellular)
    }
}

/// Bu cihazın yükleyeceği albüm dosyaları.
public enum AlbumUploadQueue {
    public static func recordName(for fileName: String) -> String { "album-\(fileName)" }

    public static func fileName(fromRecordName name: String) -> String? {
        name.hasPrefix("album-") ? String(name.dropFirst("album-".count)) : nil
    }

    /// Yalnızca kendi fotolarım; yüklenmiş ya da yolda olanlar elenir.
    public static func pending(_ photos: [AlbumPhoto], me: UUID, uploaded: Set<String>, inFlight: Set<String>) -> [AlbumPhoto] {
        photos.filter { photo in
            let name = recordName(for: photo.fileName)
            return photo.ownerID == me && !uploaded.contains(name) && !inFlight.contains(name)
        }
    }

    /// Arka planda yeni foto taranacak dönem: başlangıç gününden bitişten 7 gün sonrasının sonuna kadar.
    public static func isScanWindow(start: Date, end: Date, now: Date, calendar: Calendar = .current) -> Bool {
        let from = calendar.startOfDay(for: start)
        guard let until = calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: end)) else { return false }
        return now >= from && now < until
    }
}
```

- [ ] **Step 4: Run** → PASS.

- [ ] **Step 5: Commit**

```bash
git add ios/Packages/GezzyKit
git commit -m "Add upload network/quality policy and album upload queue rules"
```

---

### Task 2: Ayarlar — `UploadSettings`, Profil bölümü, gezi seçimi

**Files:**
- Create: `ios/Gezzy/Store/UploadSettings.swift`
- Modify: `ios/Gezzy/Features/Profile/ProfileView.swift` (yeni `uploadCard`, `privacyCard`'ın yanına)
- Modify: `ios/Gezzy/Features/Memories/SharedAlbumViews.swift` (`SharedAlbumCard` menüsü + onay açıklaması)

**Interfaces:**
- Consumes: `UploadNetwork`, `UploadQuality`, `UploadPolicy` (Task 1).
- Produces: `@MainActor @Observable final class UploadSettings { static let shared; var network: UploadNetwork; var quality: UploadQuality; func override(for: UUID) -> UploadNetwork?; func setOverride(_: UploadNetwork?, for: UUID); func network(for: UUID) -> UploadNetwork; var onChange: (() -> Void)? }` — ağ seçimi değişince `onChange` çağrılır; Task 4 bunu `AlbumUploader.kick()`'e bağlar.

- [ ] **Step 1: `UploadSettings.swift`**

```swift
import Foundation
import Observation
import GezzyKit

/// Ortak albüm yükleme tercihleri; yalnızca bu cihazda (her kişinin veri planı farklı).
@MainActor @Observable
final class UploadSettings {
    static let shared = UploadSettings()

    private static let networkKey = "gezzy.upload.network"
    private static let qualityKey = "gezzy.upload.quality"
    private static let overridesKey = "gezzy.upload.tripNetwork"

    var network: UploadNetwork {
        didSet { UserDefaults.standard.set(network.rawValue, forKey: Self.networkKey); changed() }
    }
    var quality: UploadQuality {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: Self.qualityKey) }
    }
    private var overrides: [String: String] {
        didSet { UserDefaults.standard.set(overrides, forKey: Self.overridesKey); changed() }
    }
    /// Ağ politikası değişince çağrılır (yükleyici yeniden değerlendirir).
    @ObservationIgnored var onChange: (() -> Void)?

    private init() {
        let defaults = UserDefaults.standard
        network = defaults.string(forKey: Self.networkKey).flatMap(UploadNetwork.init) ?? .wifiOnly
        quality = defaults.string(forKey: Self.qualityKey).flatMap(UploadQuality.init) ?? .optimized
        overrides = defaults.dictionary(forKey: Self.overridesKey) as? [String: String] ?? [:]
    }

    func override(for trip: UUID) -> UploadNetwork? { overrides[trip.uuidString].flatMap(UploadNetwork.init) }
    func setOverride(_ value: UploadNetwork?, for trip: UUID) { overrides[trip.uuidString] = value?.rawValue }
    func network(for trip: UUID) -> UploadNetwork { UploadPolicy.network(global: network, override: override(for: trip)) }

    private func changed() { onChange?() }
}

extension UploadNetwork {
    var title: String {
        switch self {
        case .wifiOnly: String(localized: "Yalnızca Wi-Fi")
        case .wifiAndCellular: String(localized: "Wi-Fi ve hücresel")
        }
    }
}

extension UploadQuality {
    var title: String {
        switch self {
        case .optimized: String(localized: "Optimize")
        case .original: String(localized: "Orijinal")
        }
    }
}
```

- [ ] **Step 2: Profil kartı** (`ProfileView`; `privacyCard`'ın kullanıldığı yerin üstüne `uploadCard` ekle):

```swift
    /// Ortak albüm yüklemeleri: ağ ve kalite.
    private var uploadCard: some View {
        @Bindable var settings = UploadSettings.shared
        return VStack(alignment: .leading, spacing: 12) {
            Text("Ortak albüm yüklemeleri").font(.tCaption).foregroundStyle(Color.ink2)
            Picker("Ağ", selection: $settings.network) {
                ForEach(UploadNetwork.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Kalite", selection: $settings.quality) {
                ForEach(UploadQuality.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Optimize: 2048 px JPEG, hızlı ve az yer kaplar. Orijinal: tam çözünürlük; iCloud alanını hızlı doldurur ve hücreselde çok veri harcar. Seçim yalnızca henüz yüklenmemiş fotoğrafları etkiler.")
                .font(.caption).foregroundStyle(Color.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tray()
    }
```

- [ ] **Step 3: Gezi seçimi** (`SharedAlbumCard` başlık menüsü, `SharedAlbum.isActive(trip)` iken; C planı uygulandıysa onun eklediği öğelerin altına):

```swift
                        Picker(selection: Binding(
                            get: { UploadSettings.shared.override(for: trip.id) },
                            set: { UploadSettings.shared.setOverride($0, for: trip.id) })) {
                            Text("Varsayılan (\(UploadSettings.shared.network.title))").tag(UploadNetwork?.none)
                            ForEach(UploadNetwork.allCases, id: \.self) { Text($0.title).tag(UploadNetwork?.some($0)) }
                        } label: {
                            Label("Bu gezide yükleme", systemImage: "antenna.radiowaves.left.and.right")
                        }
```

Onay açıklaması (`"Ekran görüntüleri hariç; 2048 px'e küçültülmüş kopya…"`) metnini değiştir:

```swift
                Text(UploadSettings.shared.quality == .original
                     ? String(localized: "Ekran görüntüleri hariç; fotoğrafların özgün halleriyle iCloud'a yüklenir. İstediğin fotoğrafı sonra çıkarabilirsin.")
                     : String(localized: "Ekran görüntüleri hariç; 2048 px'e küçültülmüş kopya iCloud'a yüklenir. İstediğin fotoğrafı sonra çıkarabilirsin."))
```

- [ ] **Step 4: Derle** → BUILD SUCCEEDED.

- [ ] **Step 5: Commit**

```bash
git add ios/Gezzy
git commit -m "Add album upload network and quality settings"
```

---

### Task 3: Orijinal kalitede hazırlama

**Files:**
- Modify: `ios/Gezzy/Store/PhotoLibrary.swift` (yeni `albumOriginal(for:)`)
- Modify: `ios/Gezzy/Store/AlbumSync.swift:52-53`

**Interfaces:**
- Consumes: `UploadSettings.shared.quality` (Task 2).
- Produces: `PhotoLibrary.albumOriginal(for id: String) async -> (data: Data, fileExtension: String)?`

- [ ] **Step 1: `PhotoLibrary`'ye ekle** (dosya başına `import UniformTypeIdentifiers`):

```swift
    /// Özgün fotoğraf kaynağı (düzenlenmişse düzenlenmiş tam boy). iCloud'daysa indirilir.
    func albumOriginal(for id: String) async -> (data: Data, fileExtension: String)? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .fullSizePhoto }) ?? resources.first(where: { $0.type == .photo })
        else { return nil }
        let ext = UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? "jpg"
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        final class Buffer: @unchecked Sendable { var data = Data() }
        let buffer = Buffer()
        return await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options,
                                                         dataReceivedHandler: { buffer.data.append($0) },
                                                         completionHandler: { error in
                continuation.resume(returning: error == nil && !buffer.data.isEmpty ? (buffer.data, ext) : nil)
            })
        }
    }
```

- [ ] **Step 2: `AlbumSync.sync` kaliteye göre hazırlasın.** Şu iki satırı:

```swift
            guard let data = await library.albumJPEG(for: photo.id),
                  let name = try? CoverImageStore.album.saveRaw(data, fileExtension: "jpg") else { continue }
```

şununla değiştir:

```swift
            let prepared: (data: Data, fileExtension: String)?
            switch UploadSettings.shared.quality {
            case .optimized: prepared = await library.albumJPEG(for: photo.id).map { ($0, "jpg") }
            case .original: prepared = await library.albumOriginal(for: photo.id)
            }
            guard let prepared,
                  let name = try? CoverImageStore.album.saveRaw(prepared.data, fileExtension: prepared.fileExtension) else { continue }
```

Sınıf açıklamasındaki "2048 px JPEG olarak hazırlar" → "seçilen kalitede (Optimize: 2048 px JPEG, Orijinal: özgün dosya) hazırlar".

- [ ] **Step 3: Derle** → BUILD SUCCEEDED. `AlbumThumb` ve `PhotoPage` HEIC'i `ImageIO`/`UIImage` ile açar — değişiklik gerekmez.

- [ ] **Step 4: Commit**

```bash
git add ios/Gezzy/Store
git commit -m "Prepare shared album photos in original quality when chosen"
```

---

### Task 4: Albüm dosyalarını ayrı, politikalı ve uzun ömürlü yükle — `AlbumUploader`

**Files:**
- Create: `ios/Gezzy/Store/AlbumUploader.swift`
- Modify: `ios/Gezzy/Store/CloudSync.swift` (`save` albüm dosyası yüklemez; `uploadedPhotos`/`ownAlbumUploads`/`database(for:)`/`recordID(for:)` erişimi; başarılı push sonrası `kick`)
- Modify: `ios/Gezzy/App/GezzyApp.swift` (başlatma)

**Interfaces:**
- Consumes: `AlbumUploadQueue`, `UploadPolicy` (Task 1), `UploadSettings` (Task 2).
- Produces:
  - `CloudSync` (internal): `var container: CKContainer` (zaten internal değilse aç), `func database(for: UUID) -> CKDatabase`, `func recordID(for: UUID) -> CKRecord.ID`, `func isUploaded(_ recordName: String) -> Bool`, `func markAlbumUploaded(_ fileName: String, tripID: UUID)`, `var uploadedRecordNames: Set<String>`.
  - `@MainActor @Observable final class AlbumUploader { static let shared; enum Blocker { case waitingForWiFi, offline, quotaExceeded }; private(set) var waiting: [UUID: Int]; private(set) var blocker: Blocker?; func start(store: TripStore) async; func kick() }`

- [ ] **Step 1: `CloudSync` erişimleri.** `private func database(for:)` ve `private func recordID(for:)` → `func …` (internal). `container` `private` ise `private(set) var` / `let` internal yap. Photos bölümüne:

```swift
    var uploadedRecordNames: Set<String> { uploadedPhotos }

    /// AlbumUploader başarılı yüklemeyi bildirir.
    func markAlbumUploaded(_ fileName: String, tripID: UUID) {
        uploadedPhotos.insert(AlbumUploadQueue.recordName(for: fileName))
        ownAlbumUploads[tripID.uuidString, default: []].append(fileName)
    }
```

- [ ] **Step 2: `save`'den albüm dosyalarını çıkar.** `let albumFiles … ` bloğunu ve `let files = receiptFiles + documentFiles + albumFiles` satırını şununla değiştir:

```swift
        // Ortak albüm dosyaları ağ politikasıyla ayrı yüklenir (AlbumUploader); burada yalnızca silinenler temizlenir.
        let files = receiptFiles + documentFiles
```

`for photo in photoRecords { … if photo["kind"] as? String == "album" … }` içindeki album dalını sil (artık albüm kaydı kaydedilmiyor). Silme (`deletions`) kısmı aynen kalır. `push()` içinde `try await save(trip)` başarılı olduktan sonra:

```swift
                AlbumUploader.shared.kick()
```

- [ ] **Step 3: `AlbumUploader.swift`**

```swift
import CloudKit
import Foundation
import Network
import Observation
import GezzyKit

/// Kendi ortak albüm dosyalarımı ağ politikasına göre, sistem tarafından sürdürülen (long-lived) CloudKit
/// işlemleriyle yükler. Uygulama askıya alınsa ya da kapansa da yükleme iCloud tarafından tamamlanır.
@MainActor @Observable
final class AlbumUploader {
    static let shared = AlbumUploader()

    enum Blocker: Equatable { case waitingForWiFi, offline, quotaExceeded }

    /// Seyahat → bekleyen (henüz başlatılmamış) dosya sayısı.
    private(set) var waiting: [UUID: Int] = [:]
    private(set) var blocker: Blocker?

    @ObservationIgnored private weak var store: TripStore?
    @ObservationIgnored private var inFlight: Set<String> = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    private var onWiFi = false
    private var hasNetwork = false
    @ObservationIgnored private var kickTask: Task<Void, Never>?
    private static let chunk = 12

    private var cloud: CloudSync { .shared }

    /// Açılışta bir kez: ağ izlenir, önceki oturumdan kalan uzun ömürlü işlemlere yeniden bağlanılır.
    func start(store: TripStore) async {
        self.store = store
        UploadSettings.shared.onChange = { [weak self] in self?.kick() }
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                guard let self else { return }
                self.hasNetwork = path.status == .satisfied
                self.onWiFi = path.status == .satisfied && !path.isExpensive
                self.kick()
            }
        }
        monitor.start(queue: DispatchQueue(label: "gezzy.album-upload.path"))
        await reattach()
        kick()
    }

    /// Kısa bir beklemeyle (art arda çağrılar birleşsin) bekleyenleri değerlendirir.
    func kick() {
        kickTask?.cancel()
        kickTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            run()
        }
    }

    private func run() {
        guard let store else { return }
        var waiting: [UUID: Int] = [:]
        var anyBlocked: Blocker?
        for trip in store.trips where SharedAlbum.canView(store.me.id, in: trip) {
            let pending = AlbumUploadQueue.pending(trip.albumPhotos ?? [], me: store.me.id,
                                                   uploaded: cloud.uploadedRecordNames, inFlight: inFlight)
                .filter { CoverImageStore.album.fileURL(named: $0.fileName) != nil }
            guard !pending.isEmpty else { continue }
            let network = UploadSettings.shared.network(for: trip.id)
            guard blocker != .quotaExceeded,
                  UploadPolicy.canStart(network, onWiFi: onWiFi, hasNetwork: hasNetwork) else {
                waiting[trip.id] = pending.count
                anyBlocked = blocker == .quotaExceeded ? .quotaExceeded : (hasNetwork ? .waitingForWiFi : .offline)
                continue
            }
            for start in stride(from: 0, to: pending.count, by: Self.chunk) {
                upload(Array(pending[start..<min(start + Self.chunk, pending.count)]), tripID: trip.id, network: network)
            }
        }
        self.waiting = waiting
        if blocker != .quotaExceeded { blocker = anyBlocked }
    }

    private func upload(_ photos: [AlbumPhoto], tripID: UUID, network: UploadNetwork) {
        let parent = cloud.recordID(for: tripID)
        let records: [CKRecord] = photos.compactMap { photo in
            guard let url = CoverImageStore.album.fileURL(named: photo.fileName) else { return nil }
            let record = CKRecord(recordType: "Photo",
                                  recordID: CKRecord.ID(recordName: AlbumUploadQueue.recordName(for: photo.fileName),
                                                        zoneID: parent.zoneID))
            record["name"] = photo.fileName as CKRecordValue
            record["kind"] = "album" as CKRecordValue
            record["asset"] = CKAsset(fileURL: url)
            record.setParent(parent)
            return record
        }
        guard !records.isEmpty else { return }
        let operation = CKModifyRecordsOperation(recordsToSave: records, recordIDsToDelete: nil)
        operation.savePolicy = .changedKeys
        operation.isAtomic = false
        let configuration = CKOperation.Configuration()
        configuration.allowsCellularAccess = network.allowsCellular
        configuration.isLongLived = true
        configuration.qualityOfService = .utility
        operation.configuration = configuration
        records.forEach { inFlight.insert($0.recordID.recordName) }
        attachCallbacks(operation)
        cloud.database(for: tripID).add(operation)
    }

    /// Kayıt başına sonuç: başarılıysa işaretle; işlem bitince kalanlar yeniden denenir.
    private func attachCallbacks(_ operation: CKModifyRecordsOperation) {
        operation.perRecordSaveBlock = { recordID, result in
            Task { @MainActor in AlbumUploader.shared.recordFinished(recordID, result: result) }
        }
        operation.modifyRecordsResultBlock = { result in
            Task { @MainActor in AlbumUploader.shared.operationFinished(operation, result: result) }
        }
    }

    private func recordFinished(_ recordID: CKRecord.ID, result: Result<CKRecord, Error>) {
        let name = recordID.recordName
        inFlight.remove(name)
        switch result {
        case let .success(record):
            guard let fileName = AlbumUploadQueue.fileName(fromRecordName: name),
                  let tripName = record.parent?.recordID.recordName, let tripID = UUID(uuidString: tripName) else { return }
            cloud.markAlbumUploaded(fileName, tripID: tripID)
        case let .failure(error):
            // Kayıt zaten varsa (önceki oturumda yüklenmiş) yüklenmiş say.
            if (error as? CKError)?.code == .serverRecordChanged,
               let fileName = AlbumUploadQueue.fileName(fromRecordName: name),
               let trip = store?.trips.first(where: { ($0.albumPhotos ?? []).contains { $0.fileName == fileName } }) {
                cloud.markAlbumUploaded(fileName, tripID: trip.id)
            } else if (error as? CKError)?.code == .quotaExceeded {
                blocker = .quotaExceeded
            }
        }
    }

    private func operationFinished(_ operation: CKModifyRecordsOperation, result: Result<Void, Error>) {
        (operation.recordsToSave ?? []).forEach { inFlight.remove($0.recordID.recordName) }
        if case let .failure(error) = result, (error as? CKError)?.code == .quotaExceeded { blocker = .quotaExceeded }
        kick()
    }

    /// Önceki oturumun uzun ömürlü işlemleri: geri çağırmalar yeniden bağlanır ve işlem kuyruğa geri eklenir.
    private func reattach() async {
        let container = cloud.container
        guard let ids = try? await container.allLongLivedOperationIDs() else { return }
        for id in ids {
            guard let operation = try? await container.longLivedOperation(for: id) as? CKModifyRecordsOperation,
                  (operation.recordsToSave ?? []).contains(where: { $0.recordType == "Photo" && $0["kind"] as? String == "album" })
            else { continue }
            (operation.recordsToSave ?? []).forEach { inFlight.insert($0.recordID.recordName) }
            attachCallbacks(operation)
            container.add(operation)
        }
    }

    /// Kullanıcı iCloud alanını boşalttıktan sonra (albüm ekranındaki düğme) tekrar dene.
    func retryAfterQuota() {
        blocker = nil
        kick()
    }
}
```

`CKContainer.allLongLivedOperationIDs()` / `longLivedOperation(for:)` async adları SDK'da farklıysa (`fetchAllLongLivedOperationIDs` / `fetchLongLivedOperation(withID:)` tamamlama bloklu sürümler) Xcode'un önerdiği async karşılığını kullan; davranış aynı.

- [ ] **Step 4: Başlat** (`GezzyApp` `.task` içinde `await CloudSync.shared.start(with: store)` satırından sonra):

```swift
                    await AlbumUploader.shared.start(store: store)
```

ve `.active` dalına `AlbumUploader.shared.kick()`.

- [ ] **Step 5: Albüm kartında durum** (`SharedAlbumCard.activeAlbum`, ilerleme çubuğunun altına):

```swift
        if let count = AlbumUploader.shared.waiting[trip.id], count > 0 {
            switch AlbumUploader.shared.blocker {
            case .quotaExceeded:
                HStack {
                    Label("iCloud alanı dolu · \(count) fotoğraf bekliyor", systemImage: "exclamationmark.icloud")
                    Spacer()
                    Button("Tekrar dene") { AlbumUploader.shared.retryAfterQuota() }
                }
                .font(.caption).foregroundStyle(Color.ink2)
                if UploadSettings.shared.quality == .original {
                    Text("Orijinal kalite çok yer kaplar; Profil'den Optimize'a geçebilirsin.").font(.caption).foregroundStyle(Color.ink3)
                }
            case .offline:
                Label("Bağlantı bekleniyor · \(count) fotoğraf", systemImage: "wifi.slash").font(.caption).foregroundStyle(Color.ink2)
            default:
                Label("Wi-Fi bekleniyor · \(count) fotoğraf", systemImage: "wifi").font(.caption).foregroundStyle(Color.ink2)
            }
        }
```

- [ ] **Step 6: Derle** → BUILD SUCCEEDED; `swift test` → PASS.

- [ ] **Step 7: Cihazda elle doğrula** (gerçek cihaz; simülatörde hücresel yok):
  1. Profil → Ağ: Yalnızca Wi-Fi. Wi-Fi kapat, hücresel açık → yeni albüm fotoları "Wi-Fi bekleniyor · N".
  2. Gezide "Bu gezide yükleme: Wi-Fi ve hücresel" → yükleme başlar; ekip cihazında fotolar iner.
  3. Wi-Fi'da büyük parti başlat → uygulamayı arka plana al, 2 dk bekle → ekip cihazında fotolar gelmeye devam eder.
  4. Yükleme sürerken uygulamayı kapat (app switcher'dan değil, Xcode'dan durdur) → yeniden aç → çift yükleme yok, kalanlar tamamlanır.
  5. Seyahat kaydı (ör. durak ekleme) Wi-Fi yokken hücreselde eşitlenmeye devam eder.

- [ ] **Step 8: Commit**

```bash
git add ios/Gezzy
git commit -m "Upload shared album files separately with network policy and long-lived CloudKit operations"
```

---

### Task 5: Arka planda hazırlama ve tarama

**Files:**
- Create: `ios/Gezzy/Store/AlbumBackground.swift`
- Create: `ios/Gezzy/App/AppServices.swift`
- Modify: `ios/Gezzy/App/GezzyApp.swift` (store kaynağı, BG kayıt, arka plana geçişte planlama)
- Modify: `ios/Gezzy/Store/AlbumSync.swift` (`beginBackgroundTask`, `isRunning(_:)`, süre dolunca durma)
- Modify: `ios/Gezzy/Store/CloudSync.swift` (`hasStarted`)
- Modify: `ios/project.yml` (`UIBackgroundModes`, `BGTaskSchedulerPermittedIdentifiers`)

**Interfaces:**
- Consumes: `AlbumUploadQueue.isScanWindow` (Task 1), `AlbumUploader` (Task 4), `AlbumSync`.
- Produces: `AppServices.store: TripStore` (tek örnek); `AlbumBackground.register()`, `AlbumBackground.schedule()`, `AlbumBackground.continueInBackground(tripID:tripName:)`; `AlbumSync.isRunning(_ tripID: UUID) -> Bool`.

- [ ] **Step 1: Tek `TripStore`.** `AppServices.swift`:

```swift
import Foundation

/// Arka plan görevlerinin de (sahne açılmadan) aynı seyahat deposunu kullanması için tek örnek.
@MainActor
enum AppServices {
    static let store = TripStore()
}
```

`GezzyApp`: `@State private var store = AppServices.store`.

- [ ] **Step 2: `project.yml`** (`info.properties`):

```yaml
        UIBackgroundModes:
          - remote-notification
          - processing
        BGTaskSchedulerPermittedIdentifiers:
          - com.omeraydemir.gezzy.album-sync
          - com.omeraydemir.gezzy.album-prepare.*
```

- [ ] **Step 3: `AlbumSync` arka plan koruması.** Dosya başına `import UIKit`. Sınıfa:

```swift
    func isRunning(_ tripID: UUID) -> Bool { running.contains(tripID) }

    /// Uygulama arka plana geçerken hazırlamayı kısa süre sürdürür; süre biterse kalanlar sonraki fırsata kalır.
    @MainActor private final class BackgroundToken {
        private var id: UIBackgroundTaskIdentifier = .invalid
        private(set) var expired = false
        init(name: String) {
            id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
                self?.expired = true
                self?.end()
            }
        }
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }
```

`sync(_:store:library:)` içinde `running.insert(tripID)` sonrası `let token = BackgroundToken(name: "album-sync")`, `defer` bloğuna `token.end()`. Döngünün başına:

```swift
            if token.expired { break }
```

- [ ] **Step 4: `CloudSync.hasStarted`.** `private(set) var hasStarted = false`; `start(with:)` başında `hasStarted = true`.

- [ ] **Step 5: `AlbumBackground.swift`**

```swift
import BackgroundTasks
import Foundation
import GezzyKit

/// Ortak albüm için arka plan görevleri: periyodik tarama (BGProcessingTask) ve iOS 26'da kullanıcının başlattığı
/// hazırlamanın sistem ilerlemesiyle sürmesi (BGContinuedProcessingTask).
@MainActor
enum AlbumBackground {
    static let processingID = "com.omeraydemir.gezzy.album-sync"
    static let preparePrefix = "com.omeraydemir.gezzy.album-prepare"

    /// `didFinishLaunching` içinde, dönmeden önce çağrılmalı.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: processingID, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return }
            Task { @MainActor in await handle(task) }
        }
    }

    /// Albümü açık ve tarama döneminde gezi varsa bir sonraki taramayı ister.
    static func schedule(now: Date = .now) {
        let store = AppServices.store
        let active = store.trips.contains { trip in
            SharedAlbum.canView(store.me.id, in: trip)
                && AlbumUploadQueue.isScanWindow(start: trip.startDate, end: trip.endDate, now: now)
        }
        guard active else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: processingID)
            return
        }
        let request = BGProcessingTaskRequest(identifier: processingID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGProcessingTask) async {
        let work = Task { @MainActor in
            let store = AppServices.store
            if !CloudSync.shared.hasStarted { await CloudSync.shared.start(with: store) }
            await AlbumUploader.shared.start(store: store)
            for trip in store.trips where SharedAlbum.canView(store.me.id, in: trip)
                && AlbumUploadQueue.isScanWindow(start: trip.startDate, end: trip.endDate, now: .now) {
                guard !Task.isCancelled else { break }
                await AlbumSync.shared.sync(trip.id, store: store)
            }
            store.flush()
            AlbumUploader.shared.kick()
        }
        task.expirationHandler = { work.cancel() }
        await work.value
        schedule()
        task.setTaskCompleted(success: !work.isCancelled)
    }

    /// iOS 26+: kullanıcı fotoğraflarını paylaşmaya onay verdiğinde başlayan hazırlama, uygulamadan çıkılsa da
    /// sistemin ilerleme göstergesiyle sürer. Eski sürümlerde no-op (beginBackgroundTask yeterli).
    static func continueInBackground(tripID: UUID, tripName: String) {
        guard #available(iOS 26, *) else { return }
        let identifier = "\(preparePrefix).\(tripID.uuidString)"
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            guard let task = task as? BGContinuedProcessingTask else { return }
            Task { @MainActor in await follow(task, tripID: tripID) }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
                                                       title: String(localized: "Ortak albüm hazırlanıyor"),
                                                       subtitle: tripName)
        request.strategy = .fail
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Hazırlama bitene kadar ilerlemeyi sisteme yansıtır.
    @available(iOS 26, *)
    private static func follow(_ task: BGContinuedProcessingTask, tripID: UUID) async {
        var cancelled = false
        task.expirationHandler = { cancelled = true }
        task.progress.totalUnitCount = 100
        while !cancelled {
            let progress = AlbumSync.shared.progress[tripID]
            if progress == nil && !AlbumSync.shared.isRunning(tripID) { break }
            if let progress, progress.total > 0 {
                task.progress.completedUnitCount = Int64(Double(progress.done) / Double(progress.total) * 100)
                task.updateTitle(String(localized: "Ortak albüm hazırlanıyor"),
                                 subtitle: String(localized: "\(progress.done)/\(progress.total) fotoğraf"))
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        AlbumUploader.shared.kick()
        task.setTaskCompleted(success: !cancelled)
    }
}
```

`BGContinuedProcessingTaskRequest` özellik adları (`strategy`, `.fail`) ve `updateTitle(_:subtitle:)` imzasını Xcode 27 SDK başlığından doğrula (`BackgroundTasks/BGContinuedProcessingTask.h`); farklıysa SDK'daki karşılığını kullan. `expirationHandler` içindeki `cancelled` yakalaması Swift 5 modunda uyarı verebilir; uyarı hata değil.

- [ ] **Step 6: Bağla.**
  - `AppDelegate.didFinishLaunching` içinde `return true`'dan önce: `MainActor.assumeIsolated { AlbumBackground.register() }`.
  - `GezzyApp` `.onChange(of: scenePhase)`: `.background` dalına `AlbumBackground.schedule()`.
  - `AlbumSync.consent(_:store:)` içinde `Task { await sync(...) }` satırından önce:
    `AlbumBackground.continueInBackground(tripID: tripID, tripName: store.trip(tripID)?.name ?? "")`.

- [ ] **Step 7: Derle** → BUILD SUCCEEDED; `swift test` → PASS.

- [ ] **Step 8: Cihazda elle doğrula:**
  1. Albümü aktif bir gezide uygulamayı arka plana al. Xcode'da duraklat, LLDB'de:
     `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.omeraydemir.gezzy.album-sync"]`
     → devam ettir → yeni çekilen fotolar hazırlanır ve yüklenir (ekip cihazında görünür).
  2. iOS 26 cihazda: "Fotoğraflarımı paylaş"a bas, hemen ana ekrana dön → Dynamic Island / kilit ekranında "Ortak albüm hazırlanıyor · x/y" ilerlemesi; bitince kaybolur.
  3. iOS 17/18 cihazda: aynı adım — çökme yok; hazırlama ~30 sn sürer, kalanlar uygulama açılınca tamamlanır.

- [ ] **Step 9: Commit**

```bash
git add ios/Gezzy ios/project.yml
git commit -m "Keep preparing and uploading shared album photos in the background"
```
