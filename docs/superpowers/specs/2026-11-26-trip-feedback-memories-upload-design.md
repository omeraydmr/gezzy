# Seyahat geri bildirimi: öne çıkanlar, rota paylaşımı, Fotoğraflar entegrasyonu, yükleme ayarları — tasarım

Tarih: 2026-11-26 · Durum: onay bekliyor

## Sorun

Gerçek bir seyahatte kullanımdan çıkan geri bildirim:

- Öne çıkanlar günde tek fotoğraf; plandaki yerlerle orada çekilen fotoğraflar bir araya gelmiyor.
- Rota paylaşımı ("Rotanı Gezzy ile paylaş") herkese soruluyor, katılım düşük; premium kullanıcılar hiç göndermiyor.
- Ortak albüm yalnızca Gezzy içinde; beğenilen foto kaydedilemiyor, Fotoğraflar'da albüm yok.
- Albüm yüklemesi ağ tipine bakmıyor (hücreselde de yüklüyor), kalite sabit (2048 px JPEG), uygulama arka plana
  düşünce yükleme duruyor.

## Kapsam

Dört bağımsız parça, bu sırayla; her biri ayrı commit ve kendi testleriyle:

- **A.** Rota paylaşımı varsayılan açık, premium dahil.
- **B.** Zengin öne çıkanlar: gün mozaiği, yer kartları, keşfettiklerin.
- **C.** Ortak albüm ↔ Fotoğraflar: otomatik ayna + elle kaydet / albüme ekle.
- **D.** Yükleme ayarları (ağ, kalite) ve arka planda yükleme.

Kapsam dışı: video yükleme (ayrı spec), Fotoğraflar'dan Gezzy'ye geri eşitleme (Fotoğraflar albümünde yapılan
değişiklikler Gezzy'ye yansımaz), sunucu tarafı değişiklik.

---

## A. Rota paylaşımı varsayılan açık

### Davranış

- `RouteReporter.choice` üç durumlu kalır ama yorum değişir: `nil` → **açık** sayılır. Etkin değer:
  `effectiveChoice = choice ?? .yes`. Gönderim, Profil anahtarı ve `CommunityShareCard` hep `effectiveChoice` okur.
- Daha önce açıkça `.no` seçenlerin tercihi **korunur** (verilmiş ret çiğnenmez). Profil anahtarı kalır.
- Premium artık atlanmaz: `run(store:)` içindeki premium dalı ve `skippedPremium` durumu kaldırılır.
  `isStillWanted` premium kontrolünü bırakır; `ProfileView` anahtarındaki `!isPremium` koşulu kalkar.
- Kayıtlı `skippedPremium` durumu çözülürken `.pending(lastAttempt: nil)` olarak okunur (eski kayıtlar bozulmasın;
  `State` için özel `init(from:)`). Böylece premium iken biten seyahatler de kuyruğa girer — açıklamadaki "daha önce
  bitmiş seyahatlerin dahil" ile tutarlı.

### Arayüz

- Onboarding / `SurveyFlow` içindeki `RouteSharingPrompt` sorusu ve `TripsView`'daki tek seferlik
  `RouteSharingPromptSheet` kaldırılır.
- Yerine onboarding'in son adımında **soru değil, bilgi notu**: kısa başlık + mevcut `explanation` metni
  ("…Profil'den istediğin zaman kapatabilirsin."). Seçim yapılmaz, `choice` `nil` kalır.
- Kullanılmayan `RouteSharingPrompt` / `RouteSharingPromptSheet` silinir; `explanation` metni bir yerde tutulur
  (ör. `RouteReporter.explanation`).

### Premium vaadi

- Paywall'daki "Rotan paylaşılmaz" avantajı kaldırılır; dördüncü avantaj her zaman "İşaretsiz kartlar".
- `PaywallSheet.Reason.dataSharingDeclined` ve onu açan iki yer (onboarding "Hayır" sonrası, TripsView sheet) kalkar.
- Karar (2026-11-26): mevcut aboneler dahil herkes kapsamda; Profil'den kapatabilirler. Muafiyet yok.
- Onboarding'de rota sayfası artık premium kullanıcılara da gösterilir (bilgi notu olarak);
  `SurveyPage.pages(isPremium:)` parametresiz `SurveyPage.pages` olur.

### Dış iş (kod dışı, kullanıcıda)

Gizlilik politikası ve App Store Connect → App Privacy etiketi "varsayılan açık, kapatılabilir anonim rota verisi"
olarak güncellenmeli; premium kullanıcılar da kapsamda.

### Test

`RouteReportTests`'e: `nil` seçim gönderir, `.no` göndermez, eski `skippedPremium` JSON'u `pending` olarak çözülür.

---

## B. Zengin öne çıkanlar

Hepsi cihazda; seçim mantığı `GezzyKit`'te, arayüz `Features/Memories`'te.

### B1. Gün mozaiği

- `MemoryHighlights.pick` yerine `MemoryHighlights.days(moments:favorites:hidden:perDay: 4)` →
  `[DayHighlight(day, photoIDs: [String] (1…4), stopName)]`.
- Seçim sırası (gizliler hep elenir): önce günün favorileri (çekim sırasıyla), sonra kalan yer için **farklı
  anlardan** birer foto — anlar kalabalıktan aza, eşitlikte duraklı olan önde; her anın ortadaki fotoğrafı.
  Aynı andan ikinci foto, ancak farklı an kalmadıysa alınır.
- Günde tek foto varsa tek karo. `stopName` en kalabalık anınki.
- Şerit karosu: 1 foto → mevcut 150×190 karo; 2–4 foto → aynı boyutta mozaik (2: yan yana, 3: büyük + iki küçük,
  4: 2×2). Dokununca görüntüleyici o günün fotolarıyla açılır.
- "Kart oluştur" kolajı tüm günlerin fotolarından ilk 9'u alır (mevcut davranış korunur).

### B2. Yer kartları

- `PhotoClusterer.label` anları durak **kimliğiyle** de etiketler: `Moment.stopID: UUID?` eklenir (`stopName` kalır).
- `PlaceMemories.places(moments:stops:albumPhotos:hidden:)` → `[PlaceCard(stop, photos: [PlaceCard.Item])]`.
  - Koordinatlı her durak için: aynı gündeki, durağa `radius` (400 m) içindeki anların fotoları.
  - Ortak albüm görülebiliyorsa (`SharedAlbum.canView`) albüm fotoları da koordinat + gün eşleşmesiyle eklenir;
    kendi fotolarımın albüm kopyası (`sourceKey` eşleşen) tekrar gösterilmez.
  - `Item` = `PhotoViewerContext.Item` (`.library(localIdentifier)` | `.album(fileName)`) — görüntüleyicinin mevcut öğe tipi.
  - Fotosuz durak kart üretmez. Sıra: gün, sonra `order`.
- Arayüz: öne çıkanlar şeridinin altında **"Yerler"** başlığı, yatay kartlar: kapak (ilk foto) + 2 küçük önizleme,
  durak adı, tür ikonu, `isDone` ise "Gidildi" rozeti, foto sayısı. Dokununca o yerin fotolarıyla görüntüleyici.

### B3. Keşfettiklerin

- Durakla eşleşmeyen, konumlu ve en az **5** fotolu anlar. Birbirine 300 m'den yakın olanlar tek yer sayılır
  (farklı günlerde dahi).
- Ad: `CLGeocoder` ters geocode (`areasOfInterest` → `name` → `subLocality` sırası). Sonuç koordinatın
  4 ondalığına yuvarlanmış anahtarla `UserDefaults`'ta önbelleklenir; ağ yoksa / bulunamazsa "Keşif · <gün>".
  Geocode istekleri sırayla, en fazla 10 yer.
- Arayüz: "Yerler"in altında **"Keşfettiklerin"** — aynı kart görünümü, tür ikonu yerine pusula, "Plana ekle"
  yok (YAGNI).

### Test

`MemoryHighlightsTests` (mozaik seçimi, favori önceliği, gizlenenler, farklı an kuralı), yeni `PlaceMemoriesTests`
(durak eşleşmesi, gün sınırı, albüm fotolarının eklenmesi ve tekrar elenmesi, keşif eşiği ve birleştirme).

---

## C. Ortak albüm ↔ Fotoğraflar

### İzinler

- Kaydetme: `PHPhotoLibrary.requestAuthorization(for: .addOnly)` yeterli; `NSPhotoLibraryAddUsageDescription`
  Info.plist'e (project.yml) eklenir.
- Albüm oluşturma / albüme ekleme / albümleri listeleme: `.readWrite` (tam ya da sınırlı) gerekir. Sınırlı erişimde
  albüm listesi boş gelebilir → seçicide yalnızca "Yeni albüm" gösterilir.
- İzin yoksa işlem yerine açıklayıcı uyarı + Ayarlar'a git düğmesi.

### Yeni birim: `PhotosExporter` (`Gezzy/Store`)

- `save(_ photos: [AlbumPhoto]) async throws` — Fotoğraflar arşivine kaydeder.
- `add(_ photos: [AlbumPhoto], toAlbum: PHAssetCollection) async throws`, `createAlbum(named:) async throws -> PHAssetCollection`,
  `userAlbums() -> [PHAssetCollection]`.
- Kaynak çözümü: albüm fotosu **benimse** ve `sourceKey` arşivimde bulunuyorsa mevcut `PHAsset` kullanılır (kopya
  yok); değilse albüm dosyası (`CoverImageStore.album`) `PHAssetCreationRequest` ile yeni varlık olur.
  Kendi `sourceKey` → `localIdentifier` eşlemesi `albumCandidates` taramasından cihazda tutulur (paylaşılmaz).
- Tüm değişiklikler tek `performChanges` içinde toplu.

### Otomatik ayna (gezi bazında)

- Gezi albüm ekranında anahtar: **"Fotoğraflar'da albüm"** (varsayılan kapalı). Tercih cihazda
  (`MemoryPrefs` benzeri `AlbumMirrorPrefs`), Trip'e yazılmaz.
- Açılınca "Gezzy · <Gezi adı>" albümü oluşturulur (varsa `localIdentifier` ile bulunur; kullanıcı silmişse yeniden
  oluşturulur). Görünür tüm albüm fotoları eklenir; sonra albüm değiştikçe (`AlbumSync` commit'i ve CloudSync'ten
  gelen yeni dosyalar) eksikler eklenir.
- Aynalanan fotolar `AlbumPhoto.id → localIdentifier` olarak cihazda kaydedilir; aynı foto iki kez eklenmez.
- Gezzy albümünden çıkarılan foto Fotoğraflar'dan **silinmez** (kullanıcının arşivi; silme onay gerektirir).
- Anahtar kapatılınca aynalama durur; oluşturulan albüm Fotoğraflar'da kalır.
- Dosyası henüz inmemiş foto atlanır, dosya gelince eklenir.

### Elle aktarma

- Görüntüleyicide (albüm fotosu açıkken) menü: **Kaydet**, **Albüme ekle…**.
- Albüm ızgarasında **Seç** modu: çoklu seçim → alt çubukta aynı iki işlem + seçili sayısı.
- **Albüme ekle…** sayfası: "Yeni albüm" (ad önerisi: gezi adı) + kullanıcının albümleri (`userAlbums`, ada göre).
- Sonuç: kısa onay bildirimi ("3 fotoğraf kaydedildi"). Kısmi hata: kaydedilen sayı + "x fotoğraf kaydedilemedi".

### Test

Kaynak çözümü (benim/başkasının, arşivde var/yok) ve aynalama farkı (eklenecekler = görünür − aynalanmış − dosyası
olmayan) saf fonksiyon olarak `GezzyKit`'te (`AlbumMirror.pending(...)`) test edilir. PhotoKit çağrıları elle,
cihazda doğrulanır.

---

## D. Yükleme ayarları ve arka planda yükleme

### Ayarlar

`UploadPolicy` (`GezzyKit`):

```swift
public enum UploadNetwork: String, Codable { case wifiOnly, wifiAndCellular }
public enum UploadQuality: String, Codable { case optimized, original }
```

- Profil → **"Ortak albüm yüklemeleri"** bölümü: Ağ (Yalnızca Wi-Fi / Wi-Fi ve hücresel; varsayılan Yalnızca Wi-Fi),
  Kalite (Optimize — 2048 px JPEG / Orijinal; varsayılan Optimize), altında kısa açıklama (Orijinal'in iCloud
  alanını hızlı dolduracağı).
- Gezi albüm ekranında **"Bu gezide yükleme"**: Varsayılan (…) / Yalnızca Wi-Fi / Wi-Fi ve hücresel. Gezi bazında
  yalnızca ağ seçilir (kalite genel). Tercih cihazda: `[tripID: UploadNetwork]`.
- Etkin politika: `UploadPolicy.network(for: tripID) = tripOverride ?? global`.
- Ağ değişikliği yalnızca **yeni** başlayan yüklemeleri etkiler; kalite değişikliği yalnızca henüz hazırlanmamış
  fotoları (yüklenmiş fotolar yeniden yüklenmez).

### Kalite

- `optimized`: mevcut `albumJPEG` (2048 px, JPEG).
- `original`: `PHAssetResourceManager` ile özgün fotoğraf kaynağı (HEIC/JPEG), uzantısı korunur; düzenlenmiş
  fotoğrafsa `.fullSizePhoto` kaynağı. Konum zaten `AlbumPhoto.coordinate`'te; dosyadaki EXIF olduğu gibi kalır.
- Görüntüleyiciler HEIC'i doğrudan açar (iOS 17+).

### Mimari: albüm dosyalarını seyahat kaydından ayırmak

Şu an `CloudSync.save` albüm dosyalarını seyahat kaydıyla aynı `modifyRecords` çağrısında yüklüyor. Değişiklik:

- `save` artık **albüm** dosyası yüklemez (makbuz ve belgeler aynı kalır). Albüm `Photo` kayıtlarının silinmesi de
  `save`'de kalır.
- Yeni `AlbumUploader` (`Gezzy/Store`): bekleyen kendi albüm dosyalarımı seyahat başına `CKModifyRecordsOperation`
  ile yükler.
  - `configuration.allowsCellularAccess = (policy == .wifiAndCellular)`
  - `configuration.isLongLived = true` — sistem yüklemeyi uygulama askıdayken / kapanınca sürdürür; açılışta
    `CKContainer.fetchAllLongLivedOperationIDs` ile bekleyen operasyonlara yeniden bağlanılır, tamamlananlar
    `uploadedPhotos` / `ownAlbumUploads`'a işlenir.
  - `qualityOfService = .utility`, 12'li parçalar (mevcut `AlbumSync` parçalamasıyla aynı).
  - Wi-Fi bekleyen yükleme: `NWPathMonitor` ile yolu izler; Wi-Fi yokken ve politika `wifiOnly` iken operasyon
    başlatılmaz, albüm ekranında "Wi-Fi bekleniyor · 14 fotoğraf" görünür.
- Seyahat kaydı (`AlbumPhoto` meta verisi dahil) her ağda gitmeye devam eder; ekip fotoyu dosya inene kadar
  yer tutucuyla görür (mevcut davranış).

### Arka plan

- **Hazırlama (`AlbumSync`)**: uygulama arka plana geçerken süren hazırlama `UIApplication.beginBackgroundTask`
  ile tamamlanmaya çalışılır; süre biterse kalan fotolar sonraki fırsata kalır (kayıp yok — `pendingSources` zaten
  idempotent).
- **Periyodik tarama**: `BGProcessingTask` (`com.omeraydemir.gezzy.album-sync`, `requiresNetworkConnectivity`,
  güç şartı yok). Albümü aktif, bitişinin üzerinden 7 günden az geçmiş gezilerde yeni fotoları hazırlar ve
  `AlbumUploader`'ı tetikler. Uygulama arka plana geçerken yeniden planlanır. `project.yml`:
  `UIBackgroundModes` += `processing`, `BGTaskSchedulerPermittedIdentifiers`.
- **iOS 26+**: kullanıcı albüm ekranında yükleme başlarken uygulamadan çıkarsa `BGContinuedProcessingTask` ile
  hazırlama sistem ilerleme göstergesiyle sürer (`#available(iOS 26, *)`); iOS 17–25'te yukarıdaki iki mekanizma.
- Sınır (kullanıcıya not): iOS yeni çekilen fotoğrafı arka plandaki uygulamaya anında bildirmez; tarama sistemin
  uygun gördüğü zamanda olur.

### Hata durumu

- iCloud kotası dolu (`quotaExceeded`): yükleme durur, albüm ekranında "iCloud alanı dolu" + Ayarlar düğmesi;
  Orijinal kalitedeyse Optimize önerilir.
- Ağ hatası: operasyon `isLongLived` olduğu için sistem tekrar dener; kalıcı hatalar mevcut `CloudSync` günlüğüne.

### Test

`UploadPolicy` çözümü (gezi geçersiz kılma > genel), `AlbumUploader`'ın bekleyen dosya seçimi (yüklenmiş, silinmiş,
başkasınınki elenir) saf fonksiyon olarak test edilir. Arka plan ve hücresel davranış cihazda elle: uçak modu +
Wi-Fi kapalı, uygulamayı arka plana alma, `e -l objc -- (void)[[BGTaskScheduler sharedScheduler]
_simulateLaunchForTaskWithIdentifier:@"com.omeraydemir.gezzy.album-sync"]`.

### CloudKit

Yeni kayıt tipi ya da alan yok (`Photo` kaydı aynı). Production şema dağıtımı gerekmez.

---

## Açık kalan / sonraki tur

- Video yükleme (ağ ve kalite kuralları bu tasarımı kullanır).
- Gizlilik politikası ve App Privacy etiketi güncellemesi (A).
