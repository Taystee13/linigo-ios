import SwiftUI
import MapKit

/// Carte (MapScreen.kt d'Android) : arrêts de la zone, touchés pour voir leurs départs ; une course
/// s'ouvre sur la carte avec son tracé, ses arrêts et son véhicule. Ouverte depuis une course (tripRef),
/// elle montre directement cette course.
struct MapScreen: View {
    var tripRef: (ref: String, date: Int?, stop: String?)? = nil
    var onClose: (() -> Void)? = nil

    @State private var model = MapModel()
    @State private var position: MapCameraPosition = .region(MKCoordinateRegion(center: MapModel.start, latitudinalMeters: 900, longitudinalMeters: 900))
    @State private var framedTrip: String?
    @State private var now = Date()
    @State private var started = false
    /// Hauteur du panneau du bas : 0 réduit (en-tête), 1 moyen, 2 grand
    @State private var sheet = 1

    var body: some View {
        ZStack(alignment: .bottom) {
            map
            GeometryReader { geo in overlays(height: geo.size.height) }
        }
        .background(C.bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear(perform: begin)
        // Nouvel arrêt ou nouvelle course : panneau réduit rouvert
        .onChange(of: model.selected?.key) { _, _ in if sheet == 0 { sheet = 1 } }
        .onChange(of: model.trip?.ref) { _, _ in if sheet == 0 { sheet = 1 } }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { now = $0 }
        .occupancyPopup()
    }

    private func begin() {
        guard !started else { return }
        started = true
        if let tr = tripRef {
            model.openTrip(ref: tr.ref, date: tr.date, stopId: tr.stop)
        } else if let r = model.region {
            position = .region(r)
        } else if LocationProvider.shared.hasPermission {
            // Première ouverture : centrée sur l'utilisateur si la position est déjà autorisée
            Task { if let c = await model.locate() { position = .region(MKCoordinateRegion(center: c, latitudinalMeters: 700, longitudinalMeters: 700)) } }
        }
    }

    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            if let trip = model.trip {
                let color = Color(api: trip.detail?.train.line.color, fallback: C.violet)
                if let path = trip.path {
                    // Course roulante : déjà parcouru en pâle jusqu'au véhicule, le reste en couleur
                    let cut = trip.running ? min(model.cut, path.length) : 0
                    MapPolyline(coordinates: path.coords).stroke(C.bg.opacity(0.6), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    if cut > 0 {
                        MapPolyline(coordinates: path.slice(0, cut)).stroke(color.opacity(0.35), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    MapPolyline(coordinates: path.slice(cut, path.length)).stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                ForEach(Array((trip.detail?.stops ?? []).enumerated()), id: \.offset) { i, s in
                    if let la = s.lat, let lo = s.lon {
                        Annotation(s.name, coordinate: CLLocationCoordinate2D(latitude: la, longitude: lo), anchor: .center) {
                            Circle()
                                .fill(s.isSelected ? color : C.bg)
                                .overlay(Circle().strokeBorder(color, lineWidth: 3))
                                .frame(width: s.isSelected ? 16 : 12, height: s.isSelected ? 16 : 12)
                                .opacity(s.isPassed ? 0.55 : 1)
                        }
                        .annotationTitles(s.isSelected || i == 0 || i == (trip.detail?.stops.count ?? 0) - 1 ? .automatic : .hidden)
                    }
                }
                if let d = trip.detail, let path = trip.path, let dist = model.shown {
                    Annotation(d.train.line.shortName, coordinate: path.point(at: dist), anchor: .center) {
                        VehicleMarker(d: d)
                    }
                    .annotationTitles(.hidden)
                }
            } else if !model.tooFar {
                ForEach(model.stops, id: \.key) { p in
                    Annotation(p.name, coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), anchor: .center) {
                        StopPin(p: p, selected: model.selected?.key == p.key)
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { model.select(p) } }
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls { MapCompass() }
        .onMapCameraChange(frequency: .onEnd) { ctx in model.onArea(ctx.region) }
        .onChange(of: model.trip?.shape.count ?? 0) { _, _ in frameTrip() }
        .onChange(of: model.trip?.detail != nil) { _, _ in frameTrip() }
    }

    /// Cadre la course une seule fois, au premier tracé
    private func frameTrip() {
        guard let trip = model.trip, framedTrip != trip.ref else { return }
        guard let pts = trip.path?.coords, pts.count >= 2 else { return }
        framedTrip = trip.ref
        let lats = pts.map(\.latitude), lons = pts.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: (lats.max()! - lats.min()!) * 1.4 + 0.004, longitudeDelta: (lons.max()! - lons.min()!) * 1.4 + 0.004)
        withAnimation(.easeInOut(duration: 0.7)) { position = .region(MKCoordinateRegion(center: center, span: span)) }
    }

    @ViewBuilder private func overlays(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                if let onClose {
                    FloatingButton(symbol: "x", label: t("map.close"), action: onClose)
                }
                Spacer()
            }
            .padding(12)
            if model.tooFar && model.trip == nil {
                Text(t("map.zoomIn"))
                    .font(T.small).foregroundStyle(C.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .glassSurface()
                    .padding(.top, onClose == nil ? 12 : 0)
            }
            Spacer()
            if model.selected == nil && model.trip == nil {
                HStack {
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        if model.geoDenied {
                            Text(t("map.geoDenied")).font(T.tiny).foregroundStyle(C.late).padding(8).glassSurface()
                        }
                        FloatingButton(symbol: "locateFixed", label: t("map.aroundMe"), tint: model.locating ? C.violet : C.text) {
                            Task {
                                if let c = await model.locate() {
                                    withAnimation(.easeInOut(duration: 0.8)) {
                                        position = .region(MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600))
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }
            if model.selected != nil || model.trip != nil {
                panel(height: height).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    /// Panneau de l'arrêt ou de la course, posé en bas sur la carte (verre sur iOS 26). Poignée : glisser vers
    /// le haut l'agrandit, vers le bas le réduit ; un toucher bascule réduit ↔ moyen (comme le site)
    private func panel(height: CGFloat) -> some View {
        let maxH: CGFloat = sheet == 2 ? max(420, height * 0.82) : 420
        return VStack(spacing: 0) {
            Capsule().fill(C.text2.opacity(0.5)).frame(width: 40, height: 5)
                .frame(maxWidth: .infinity, minHeight: 22)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.25)) { sheet = sheet == 0 ? 1 : 0 } }
                .accessibilityElement()
                .accessibilityLabel(t("map.resize"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { withAnimation { sheet = sheet == 0 ? 1 : 0 } }
            HStack(spacing: 0) {
                if model.trip != nil && model.selected != nil {
                    IconButton(symbol: "chevronLeft", label: t("map.backToStop")) { withAnimation { model.closeTrip() } }
                }
                VStack(alignment: .leading, spacing: 1) {
                    if let s = model.selected {
                        Text(s.name).font(lf(20, 700)).foregroundStyle(C.text).lineLimit(1)
                        Text((s.operators ?? []).map(operatorName).joined(separator: " · ")).font(T.tiny).foregroundStyle(C.text2)
                    } else if let d = model.trip?.detail {
                        Text(t("app.course.openMap")).font(lf(20, 700)).foregroundStyle(C.text).lineLimit(1)
                        Text(operatorName(d.train.operator_)).font(T.tiny).foregroundStyle(C.text2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .padding(.leading, model.trip != nil && model.selected != nil ? 0 : 12)
                if onClose == nil || model.selected != nil {
                    IconButton(symbol: "x", label: t("map.close")) { withAnimation { model.select(nil) } }
                }
            }
            if sheet > 0 {
                Divider().overlay(C.line)
                if let trip = model.trip {
                    tripPanel(trip)
                } else {
                    boardPanel
                }
            }
        }
        .frame(maxHeight: maxH)
        .glassSurface(tint: C.bg.opacity(0.55), fill: C.bg)
        .gesture(
            DragGesture(minimumDistance: 20).onEnded { g in
                let dy = g.translation.height
                withAnimation(.easeOut(duration: 0.25)) {
                    if dy < -25 { sheet = dy < -160 ? 2 : min(2, sheet + 1) }
                    else if dy > 25 { sheet = dy > 160 ? 0 : max(0, sheet - 1) }
                }
            }
        )
        .padding(.horizontal, 8).padding(.bottom, 8)
    }

    private var boardPanel: some View {
        ScrollView {
            VStack(spacing: 0) {
                if model.boardError {
                    StateMessage(text: t("map.error"), color: C.cancel)
                } else if let b = model.board {
                    if b.departures.isEmpty {
                        StateMessage(text: t("map.none"))
                    } else {
                        ForEach(Array(b.departures.enumerated()), id: \.offset) { i, d in
                            Button {
                                if let tr = d.train { withAnimation { model.openTrip(ref: tr.ref, date: tr.serviceDate, stopId: model.selected?.id) } }
                            } label: {
                                DepartureRow(d: d, now: now, index: i)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    StateMessage(text: t("map.loading"))
                }
                if let s = model.selected {
                    OutlineButton(title: t("map.allDepartures"), icon: "arrowRight") {
                        Router.shared.push(.stop(id: s.id, name: s.name))
                    }
                    .padding(12)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func tripPanel(_ trip: MapTrip) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d = trip.detail {
                HStack(spacing: 10) {
                    LineBadge(line: d.train.line)
                    Text(d.train.headsign).font(T.row).foregroundStyle(C.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let n = d.nextStopName {
                    Text(t("train.nextStop", ["name": n])).font(T.small).foregroundStyle(C.text2).padding(.top, 6)
                }
                let gps = d.vehiclePosition != nil && d.vehiclePosition?.prediction == nil
                HStack(spacing: 8) {
                    square2.fill(gps ? C.violet : C.surface2).frame(width: 10, height: 10)
                    Text(t(gps ? "map.gpsLive" : "map.estimated")).font(T.tiny).foregroundStyle(C.text2)
                }
                .padding(.top, 6)
                if onClose == nil {
                    OutlineButton(title: t("map.tripDetails"), icon: "arrowRight") {
                        Router.shared.push(.course(ref: trip.ref, date: trip.date, stop: trip.stopId))
                    }
                    .padding(.top, 10)
                }
                // Affluence au départ de l'arrêt ; un toucher ouvre le signalement (comme l'encart du véhicule)
                if let info = d.occupancy, info.value != nil || OccupancyReporter.shared.canReport(d) {
                    ChipsWithOccupancy(d: d) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t("occupancy.title")).font(lf(15, 600)).foregroundStyle(C.text)
                            Text(t("occupancy.atStop", ["stop": info.stopName])).font(T.tiny).foregroundStyle(C.text2).lineLimit(1)
                        }
                        .frame(minHeight: 48)
                    }
                    .id(OccupancyReporter.key(d))
                    .padding(.top, 10)
                }
            } else {
                StateMessage(text: t("map.loading"))
            }
        }
        .padding(12)
    }
}

/// Bouton rond posé sur la carte
private struct FloatingButton: View {
    let symbol: String
    let label: String
    var tint: Color = C.text
    let action: () -> Void

    var body: some View {
        IconButton(symbol: symbol, label: label, tint: tint, action: action)
            .glassSurface(interactive: true)
    }
}

/// Arrêt sur la carte : panneau carré aux couleurs du réseau, avec le pictogramme du mode
private struct StopPin: View {
    let p: MapPoint
    let selected: Bool

    var body: some View {
        let op = OPERATORS[filterGroup(p.operators?.first ?? "tec")]
        let bg = Color(hex: op?.color ?? 0xB6A6FF)
        let fg = Color(hex: op?.textColor ?? 0x111111)
        LucideIcon(name: Lucide.mode(p.mode), size: selected ? 18 : 14, tint: fg, stroke: 2.4)
            .frame(width: selected ? 30 : 22, height: selected ? 30 : 22)
            .background(bg, in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(selected ? C.text : Color.black.opacity(0.35), lineWidth: selected ? 2 : 1))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(p.name)
            .accessibilityAddTraits(.isButton)
    }
}

/// Véhicule de la course (comme le site) : pastille ronde aux couleurs de la ligne avec le mode ; position
/// GPS : bord plein, halo et ondes ; position estimée : bord en pointillés, un peu transparente
private struct VehicleMarker: View {
    let d: TrainDetailResponse

    var body: some View {
        let gps = d.vehiclePosition != nil && d.vehiclePosition?.prediction == nil
        let bg = Color(api: d.train.line.color, fallback: C.violet)
        let fg = Color(api: d.train.line.textColor, fallback: C.text)
        LucideIcon(name: Lucide.mode(d.train.mode), size: 20, tint: fg, stroke: 2.4)
            .frame(width: 38, height: 38)
            .background(bg, in: Circle())
            .overlay(Circle().strokeBorder(C.bg, style: StrokeStyle(lineWidth: 3, dash: gps ? [] : [4, 3])))
            .background(Circle().fill(bg.opacity(gps ? 0.33 : 0)).frame(width: 50, height: 50))
            .overlay(alignment: .topTrailing) {
                if gps {
                    GpsWaves().stroke(C.violet, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 14, height: 14)
                        .offset(x: 9, y: -9)
                }
            }
            .opacity(gps ? 1 : 0.85)
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .accessibilityLabel(d.train.line.shortName)
    }
}

/// Ondes du GPS (deux arcs, comme sur le site)
private struct GpsWaves: Shape {
    func path(in r: CGRect) -> Path {
        let k = r.width / 24
        var p = Path()
        // Arc depuis le coin bas-gauche (4, 20) : rayons 7,5 et 16
        for radius in [7.5, 16.0] {
            var arc = Path()
            arc.addArc(center: CGPoint(x: r.minX + 4 * k, y: r.minY + 20 * k), radius: radius * k,
                       startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            p.addPath(arc)
        }
        return p
    }
}
