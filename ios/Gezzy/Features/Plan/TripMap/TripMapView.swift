import MapKit
import SwiftUI
import GezzyKit

/// Tam ekran gezi haritası: gün ya da bütün gezi, durak kartı, konum ve sıradaki durak.
struct TripMapView: View {
    @Environment(TripStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.tripPalette) private var palette
    @Environment(\.tripTint) private var tint
    let tripID: UUID
    @State private var selection: TripMapSelection
    @State private var selectedID: Stop.ID?
    @State private var camera: MapCameraPosition = .automatic
    @State private var visibleCamera: MapCamera?
    /// Son çerçevelenen içerik; görünüm yeniden belirince kullanıcının kamerası bozulmaz.
    @State private var framed: FrameKey?
    /// Harita ilk çalıştığında kurulur; her `init`'te yeni konum yöneticisi oluşmaz.
    @State private var location: LocationProvider?
    @State private var isVisible = false
    /// Sıradaki durak hesabının günü; gün değişince yenilenir.
    @State private var now = Date.now
    @State private var height: CGFloat = 0
    @State private var editing: Stop?
    @State private var isShowingLookAround = false
    @State private var isAskingForSettings = false
    /// Düğmeye basıldı ama konum henüz gelmedi: ilk konumda oraya gidilir.
    @State private var goesToUser = false
    @AppStorage("gezzy.map.satellite") private var isSatellite = false

    private struct FrameKey: Hashable {
        let selection: TripMapSelection
        let points: [Coordinate]
    }

    init(tripID: UUID, day: Date) {
        self.tripID = tripID
        // Çipler gün başlangıçlarıdır (`trip.days()`).
        _selection = State(initialValue: .day(Calendar.current.startOfDay(for: day)))
    }

    var body: some View {
        if let trip = store.trip(tripID) {
            screen(trip)
        } else {
            Color.clear.onAppear { dismiss() }
        }
    }

    private func screen(_ trip: Trip) -> some View {
        let content = TripMapContent.make(trip: trip, selection: selection)
        let selected = content.pins.first { $0.id == selectedID }?.stop
        let offline = offlineImage
        // Konum yalnızca harita görünürken ve uygulama öndeyken; kayıtlı görüntü ya da sokak görünümü haritayı örtüyorsa gerekmez.
        let usesLocation = isVisible && scenePhase != .background && offline == nil && !isShowingLookAround
        return Group {
            if let offline {
                ZoomableImage(image: offline)
                    // Görüntü yalnızca kuruluşta alınır; gün değişince yeniden kurulur.
                    .id(selection)
                    .ignoresSafeArea()
                    .background(Color.black)
            } else {
                map(content, trip: trip)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { topBar(trip, showsOfflineNote: !NetworkMonitor.shared.isOnline && offline == nil) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if offline == nil { bottom(content, selected: selected, trip: trip) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .onChange(of: trip.days(), initial: true) { _, days in
            // Seçili gün artık gezide değilse (tarih değişti) bütün gezi gösterilir.
            if case .day(let day) = selection, !days.contains(day) { selection = .all }
        }
        .onChange(of: selection) { _, _ in
            selectedID = nil
            goesToUser = false
        }
        .onChange(of: selected?.id) { _, id in
            // Durak silindi ya da konumu kalktı: kart kapanır.
            if id == nil { selectedID = nil }
            guard let coordinate = selected?.coordinate else { return }
            goesToUser = false
            center(coordinate.clLocation)
        }
        .onChange(of: location?.location) { _, new in
            guard goesToUser, let new else { return }
            goesToUser = false
            center(new.coordinate)
        }
        .onChange(of: location?.isDenied ?? false) { _, denied in
            // İzin verilmedi: Ayarlar'dan sonra verilirse kamera kendiliğinden atlamaz.
            if denied { goesToUser = false }
        }
        .onAppear { isVisible = true }
        .onDisappear {
            isVisible = false
            isShowingLookAround = false
            // Kapanan görünümde onChange çalışmayabilir.
            stopLocation()
        }
        .onChange(of: usesLocation, initial: true) { _, uses in
            if uses { startLocation() } else { stopLocation() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in now = .now }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = .now }
        }
        .onChange(of: camera.positionedByUser) { _, moved in
            // Kullanıcı haritayı kaydırdı: geç gelen konum kamerayı geri çekmez.
            if moved { goesToUser = false }
        }
        .task(id: goesToUser && isAuthorized) {
            guard goesToUser && isAuthorized else { return }
            // İzin sorusu açıkken sayılmaz; konum bu sürede gelmezse istek düşer.
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { goesToUser = false }
        }
        .sheet(item: $editing) { stop in
            StopDetailsSheet(stop: stop, center: trip.destination(on: stop.day).coordinate) { saved in
                store.applyStopEdit(saved, in: tripID)
            }
        }
        .alert("Konum izni kapalı", isPresented: $isAskingForSettings) {
            Button("Ayarlar'ı aç") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Haritada yerini görmek için Ayarlar'dan konum iznini aç.")
        }
    }

    // MARK: Konum

    private func startLocation() {
        let provider = location ?? LocationProvider()
        location = provider
        provider.activate()
    }

    private func stopLocation() {
        goesToUser = false
        location?.deactivate()
    }

    private func showLookAround(_ scene: MKLookAroundScene) {
        guard LookAroundViewer.present(scene, onClose: { isShowingLookAround = false }) else { return }
        isShowingLookAround = true
    }

    private var isAuthorized: Bool { location?.isAuthorized ?? false }

    // MARK: Harita

    private func map(_ content: TripMapContent, trip: Trip) -> some View {
        Map(position: $camera, selection: $selectedID) {
            TripMapLayers(content: content, palette: palette, tint: tint, isAll: selection == .all, selectedID: selectedID)
            // İzin yokken eklenmez; harita açılışı izin istemez.
            if isAuthorized { UserAnnotation() }
        }
        // Konum noktası uygulamanın mürekkep rengini değil sistem mavisini alır; düğmelerimiz katmanın dışında.
        .tint(Color.blue)
        .mapStyle(isSatellite ? .hybrid(elevation: .flat, pointsOfInterest: .excludingAll) : .quiet)
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange { visibleCamera = $0.camera }
        // Yalnızca seçim ya da noktalar değişince; gidildi işareti kamerayı oynatmaz.
        .task(id: FrameKey(selection: selection, points: content.framing)) { frame(content, trip: trip) }
        .overlay(alignment: .trailing) { sideButtons }
    }

    private func frame(_ content: TripMapContent, trip: Trip) {
        let key = FrameKey(selection: selection, points: content.framing)
        guard framed != key else { return }
        framed = key
        var points = content.framing
        if points.isEmpty, let city = cityCoordinate(trip) { points = [city] }
        camera = MapFraming.position(points.map(\.clLocation))
    }

    /// Konumlu durağı olmayan seçimde bakılacak şehir.
    private func cityCoordinate(_ trip: Trip) -> Coordinate? {
        if case .day(let day) = selection { return trip.destination(on: day).coordinate }
        return trip.destination.coordinate
    }

    /// Yakınlığı (ve yönü) koruyarak noktayı görünür alanın ortasına alır. Bölge yerine kamera uzaklığı kullanılır:
    /// görünen bölge kartın altını da kapsar, her dokunuşta biraz daha uzaklaşırdı.
    private func center(_ coordinate: CLLocationCoordinate2D) {
        withAnimation(.easeInOut(duration: 0.35)) {
            if let visibleCamera {
                camera = .camera(MapCamera(centerCoordinate: coordinate, distance: visibleCamera.distance,
                                           heading: visibleCamera.heading, pitch: visibleCamera.pitch))
            } else {
                camera = MapFraming.position([coordinate])
            }
        }
    }

    private var sideButtons: some View {
        VStack(spacing: 10) {
            mapButton(isSatellite ? "map" : "globe.europe.africa", isSatellite ? "Standart harita" : "Uydu görünümü") {
                isSatellite.toggle()
            }
            mapButton(isAuthorized ? "location.fill" : "location", "Konumuma git", action: goToUser)
        }
        .padding(.trailing, 12)
    }

    private func mapButton(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func goToUser() {
        guard let location else { return }
        if location.isDenied {
            isAskingForSettings = true
        } else if let current = location.location {
            center(current.coordinate)
        } else {
            // Kamera aynı yere sabitlenir; sonraki kullanıcı hareketi `positionedByUser` ile anlaşılır.
            if camera.positionedByUser, let visibleCamera { camera = .camera(visibleCamera) }
            goesToUser = true
            location.requestAccess()
        }
    }

    // MARK: Üst

    private func topBar(_ trip: Trip, showsOfflineNote: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.circleIcon)
                    .accessibilityLabel("Kapat")
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip(.all, title: String(localized: "Tümü"), isDimmed: false)
                            ForEach(trip.days(), id: \.self) { day in
                                chip(.day(day), title: AppFormat.dayPill(day),
                                     isDimmed: !trip.stops(on: day).contains { $0.coordinate != nil })
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onAppear { reader.scrollTo(selection, anchor: .center) }
                    .onChange(of: selection) { _, new in
                        withAnimation(.easeInOut(duration: 0.25)) { reader.scrollTo(new, anchor: .center) }
                    }
                }
            }
            .padding(.horizontal, 12)
            if showsOfflineNote {
                Label("Çevrimdışısın; harita eksik görünebilir", systemImage: "wifi.slash")
                    .font(.system(.caption, weight: .semibold))
                    .foregroundStyle(Color.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .padding(.vertical, 8)
    }

    private func chip(_ value: TripMapSelection, title: String, isDimmed: Bool) -> some View {
        let isSelected = selection == value
        return Button {
            selection = value
        } label: {
            Text(title)
                .font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(isSelected ? Color.white : Color.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    if isSelected { Capsule().fill(tint) } else { Capsule().fill(.regularMaterial) }
                }
                .opacity(isDimmed && !isSelected ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isDimmed ? Text("Konumlu durak yok") : Text(verbatim: ""))
        .id(value)
    }

    /// Çevrimdışıyken seçili günün kayıtlı görüntüsü.
    private var offlineImage: UIImage? {
        guard !NetworkMonitor.shared.isOnline, case .day(let day) = selection else { return nil }
        return OfflineMapStore.shared.image(tripID: tripID, day: day)
    }

    // MARK: Alt

    @ViewBuilder
    private func bottom(_ content: TripMapContent, selected: Stop?, trip: Trip) -> some View {
        VStack(spacing: 8) {
            if let selected {
                StopMapCard(stop: selected, hours: trip.hoursStatus(of: selected), canEdit: store.canEdit(trip),
                            maxHeight: height > 0 ? height * 0.55 : .infinity,
                            onToggleDone: { store.toggleStopDone(selected.id, in: tripID) },
                            onEdit: { editing = selected },
                            onLookAround: showLookAround, onClose: { selectedID = nil })
            } else if let next = nextStop(trip) {
                Button { selectedID = next.stop.id } label: { nextRow(next) }.buttonStyle(.plain)
            }
            if selected == nil && content.pins.isEmpty {
                Text(selection == .all ? "Bu gezide konumlu durak yok" : "Bu günde konumlu durak yok")
                    .font(.tBody)
                    .foregroundStyle(Color.ink2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .animation(.spring(duration: 0.3), value: selected?.id)
    }

    private func nextStop(_ trip: Trip) -> NextStop.Info? {
        guard NextStop.isRelevant(selection: selection, today: now, days: trip.days()),
              let here = location?.location else { return nil }
        return NextStop.info(stops: trip.stops(on: now),
                             here: Coordinate(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude),
                             accuracy: here.horizontalAccuracy)
    }

    private func nextRow(_ next: NextStop.Info) -> some View {
        let distance = AppFormat.distance(meters: next.meters)
        return HStack(spacing: 10) {
            Image(systemName: "figure.walk").foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text("Sıradaki: \(next.stop.name)").font(.tBodyStrong).foregroundStyle(Color.ink).lineLimit(1)
                Group {
                    if let minutes = next.minutes { Text("\(distance) · ≈ \(minutes) dk") } else { Text(verbatim: distance) }
                }
                .font(.caption)
                .foregroundStyle(Color.ink2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.up").font(.caption.weight(.semibold)).foregroundStyle(Color.ink3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.tray, style: .continuous))
        .contentShape(Rectangle())
    }
}
