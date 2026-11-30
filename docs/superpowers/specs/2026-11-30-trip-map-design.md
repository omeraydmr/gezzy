# Gezi haritası: tam ekran, konum ve durak kartı — tasarım

Tarih: 2026-11-30 · Durum: onay bekliyor

## Sorun

- Uygulama kullanıcının konumunu kullanmıyor; haritada "buradasın" noktası yok, sıradaki durağın uzaklığı görünmüyor.
- Haritalar sayfa içinde 220–240 pt ve tek gün. Tam ekran harita ve bütün geziyi gösteren harita yok.
- Kaydırılan sayfadaki plan haritası parmak hareketini yakalıyor (sayfa mı harita mı kaydırılıyor belli değil).
- Plan haritasındaki pinler dokunmaya tepki vermiyor.
- Yol tarifi hep yürüyüş olarak açılıyor.

## Kararlar (2026-11-30)

- Plan sekmesindeki küçük harita **önizleme** olur; dokununca tam ekran açılır.
- Konum: nokta + **sıradaki durak**. Arka plan konumu ve otomatik "Gidildi" yok.
- Tam ekran harita **seçili günle** açılır; "Tümü" ve gün çipleriyle geçilir.
- SwiftUI `Map` ile yapılır (iOS 17); `MKMapView`'e geçilmez.

## Kapsam dışı

Place ID ve Apple yer kartı (iOS 18, ikinci paket), `CLGeocoder` geçişi, sürelerin diskte saklanması, pin kümeleme,
sokakları izleyen gerçek rota çizgisi, bisiklet, yer seçici (`PlacePickerSheet`) ve `StopLocationPicker` haritaları.

## 1. Küçük haritalar

- **Plan (`PlanSection.map`)**: etkileşimsiz (`interactionModes: []`, dokunma almaz). Üstünde tüm alanı kaplayan bir
  düğme; sağ üstte büyütme simgesi (`arrow.up.left.and.arrow.down.right`). Dokununca `TripMapView` o günle açılır.
  Erişilebilirlik etiketi: "Haritayı büyüt". Stil: `.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll)`.
- Çevrimdışıyken önizlemenin yerine geçen `OfflineMapImage` bugünkü gibi kalır.
- **Anılar (`MemoryJournal.map`)**: yalnızca aynı soluk stile geçer; dokunma ve kaydırma değişmez.

## 2. Tam ekran harita (`TripMapView`)

`.fullScreenCover` ile açılır. Girdi: gezi kimliği ve açılış günü. Gezi silinirse kapanır.

- **Üst çubuk**: kapat düğmesi + yatay kaydırılan çipler: "Tümü" ve gezinin günleri (koordinatlı durağı olmayan gün soluk
  ama seçilebilir). Seçim değişince açık durak kartı kapanır ve kamera yeni içeriğe oturur.
- **Gün seçili**: numaralı pinler (bugünkü durak renkleri, gidilen gri), günün başlangıç/bitiş işaretleri (otel,
  havalimanı) ve kesikli rota. Plan sekmesindeki çizimle aynı içerik; ortak bir içerik bileşeninden gelir.
- **Tümü**: koordinatlı tüm duraklar; renk güne göre (`palette.pin(günSırası)`, palet biterse başa döner), numara o gündeki
  sıra. Her günün rotası kendi renginde. Gidilen duraklar yarı saydam. Oteller bir kez çizilir, havalimanları çizilmez.
  Pine dokununca o durağın kartı açılır; güne geçmek için üstteki çip kullanılır.
- **Sağ düğmeler**: standart/uydu (`.hybrid`, son seçim hatırlanır) ve konumum. Pusula ve ölçek MapKit'in kendi
  denetimleri. Apple logosu ve yasal bağlantı, kart açıkken de görünür kalır (`safeAreaPadding`).
- **Boş gün**: kamera şehrin koordinatına gider; koordinat yoksa MapKit varsayılanı. Altta "Bu günde konumlu durak yok".
- **Çevrimdışı**: gün seçiliyse ve kayıtlı görüntü varsa o gösterilir (pin dokunması yok). Yoksa harita kalır ve üstte
  "Çevrimdışısın; harita eksik görünebilir" bandı çıkar. "Tümü"nde hep bant.
- Kamera çerçeveleme `MapFraming` ile. Kart açılınca seçili pin, kartın örtmediği alanın ortasına gelir.

## 3. Durak kartı (`StopMapCard`)

Pine dokununca altta, haritanın üstünde duran küçük kart (sheet değil; harita kullanılmaya devam eder). Boşluğa
dokununca ya da kapat düğmesiyle kapanır. Seçili pin 1,25 kat büyür ve adı görünür.

- İçerik: ad, tür simgesi, gün ve saat (varsa), adres (varsa), açılış durumu (Plan'daki kuralla aynı metin).
- **Look Around**: `MKLookAroundSceneRequest` ile yüklenir; sahne varsa kartta küçük önizleme, dokununca tam ekran
  (`lookAroundViewer`). Sahne yoksa, yüklenirken ya da hata olursa yer ayrılmaz.
- Düğmeler: **Yol tarifi** (bölüm 4), **Gidildi / Gidilmedi** ve **Düzenle** (son ikisi `store.canEdit(trip)` ise).
  Düzenle mevcut durak düzenleme sayfasını açar; kaydedince kart güncel veriyi gösterir, durak silinirse kapanır.

`LookAroundLoader`: koordinat anahtarıyla bellekte önbellek. "Sahne yok" sonucu da önbelleğe alınır; ağ hatası alınmaz.
Kart değişince önceki istek iptal edilir, geç gelen sonuç yok sayılır.

## 4. Yol tarifi

`DirectionsMode { walking, transit, driving }`, son seçim cihazda (`gezzy.directions.mode`, varsayılan yürüyüş).

- Kartta ve durak listesindeki `StopActionsPopover`'da üç seçenekli seçici + "Apple Haritalar" ve "Google Haritalar".
- `StopDirections.openAppleMaps(_:mode:)` → `MKLaunchOptionsDirectionsModeWalking/Transit/Driving`;
  `googleMapsURL(_:mode:)` → `travelmode=walking|transit|driving`.

## 5. Konum (`LocationProvider`)

`@MainActor @Observable`, `CLLocationManager` sarmalayıcısı; doğruluk `kCLLocationAccuracyNearestTenMeters`,
`distanceFilter` 20 m.

- **İzin**: yalnızca konumum düğmesine basınca `requestWhenInUseAuthorization()`. Harita açılırken izin sorulmaz; izin
  zaten verilmişse konum harita açılınca başlar. Reddedilmiş ya da kısıtlıysa açıklama + Ayarlar düğmesi.
- **Süre**: yalnızca `TripMapView` görünürken ve uygulama öndeyken. Kapanınca ya da arka plana geçince durur. Konum
  kaydedilmez, hiçbir sunucuya gönderilmez, `MKDirections`'a verilmez.
- **Düğme**: konum varsa kamerayı kullanıcıya götürür; henüz yoksa ilk konum gelince götürür.
- **Info.plist**: `NSLocationWhenInUseUsageDescription` = "Haritada nerede olduğunu ve sıradaki durağına uzaklığını
  göstermek için konumunu kullanır; örneğin Nyhavn'a 8 dakika yürüme mesafesinde olduğunu gösterir. Konumun kaydedilmez."
  İngilizcesi `InfoPlist.xcstrings`'e eklenir.

### Sıradaki durak

Haritanın altında tek satır: "Sıradaki: Tivoli · 650 m · ≈ 8 dk". Dokununca o durağın kartı açılır. Kart açıkken gizlenir.

- Yalnızca bugün gezi günlerinden biriyse ve seçim bugün ya da "Tümü" ise.
- Durak: bugünün sırasındaki ilk gidilmemiş **ve** koordinatlı durak. Hepsi gidildiyse satır yok.
- Uzaklık kuş uçuşu (`Geo.distance`), süre `Geo.walkingMinutes`; ikisi de cihazda. 5 km'den uzaksa süre yazılmaz.
- Konum yoksa, doğruluk 200 m'den kötüyse (ya da geçersizse) veya uzaklık 50 km'den fazlaysa satır gizlenir.

## Birimler

| Birim | Yer | Sorumluluk |
|---|---|---|
| `NextStop` | GezzyKit | Sıradaki durağı seçer, gizleme eşiklerini uygular |
| `TripMapContent` | GezzyKit | Seçime (gün/tümü) göre pinler: durak, numara, gün sırası, rota noktaları |
| `DirectionsMode` | GezzyKit | Araç seçimi ve Google `travelmode` değeri |
| `TripMapView`, `StopMapCard`, `TripMapLayers` | `Features/Plan/TripMap` | Ekran, kart, Plan ile ortak harita içeriği |
| `LocationProvider`, `LookAroundLoader` | `Store` | Konum ve sokak görünümü |

## Hata ve izin durumları

- Konum hatası (`kCLErrorLocationUnknown`): sessiz, beklenir. `kCLErrorDenied`: durum yeniden okunur, reddedildi akışı.
- Yaklaşık konum izni: nokta gösterilir; doğruluk eşiği yüzünden sıradaki durak satırı gizli kalır.

## Test

- GezzyKit: `NextStop` (gidilen ve koordinatsız atlanır, 200 m / 50 km / 5 km sınırları, geçersiz doğruluk),
  `TripMapContent` (gün ve tümü, numara, gün sırası, koordinatsız durak), `DirectionsMode`.
- Simülatör: `simctl location` ile Kopenhag; demo seyahatinde izin ver / reddet, gün ve Tümü, kart, Look Around olan ve
  olmayan nokta, uydu, VoiceOver etiketleri, koyu tema. Sıradaki durak için bugünü kapsayan demo gezi gerekir.
- Cihaz: gerçek GPS, yaklaşık konum izni, uçak modu.

Yeni metinlerin İngilizcesi `Localizable.xcstrings`'e eklenir. App Privacy etiketi değişmez (konum toplanmıyor).
