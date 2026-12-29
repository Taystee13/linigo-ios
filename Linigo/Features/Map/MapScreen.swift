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
        // Panneau moyen dès qu'un arrêt ou une course s'ouvre, réduit à son titre sinon (comme le site)
        .onChange(of: model.selected?.key) { _, _ in resize(model.selected != nil || model.trip != nil ? 1 : 0) }
        .onChange(of: model.trip?.ref) { _, _ in resize(model.selected != nil || model.trip != nil ? 1 : 0) }
        .ticking(every: 5) { now = $0 }
        .occupancyPopup()
    }

    private func begin() {
        guard !started else { return }
        started = true
        sheet = tripRef != nil || model.selected != nil ? 1 : 0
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
                ForEach(model.visibleStops, id: \.key) { p in
                    Annotation(p.name, coordinate: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon), anchor: .center) {
                        StopPin(p: p, selected: model.selected?.key == p.key)
                            .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { model.select(p) } }
                            .accessibilityAction { model.select(p) }
                            .accessibilityHint(t("common.seeDepartures"))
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
        // Le panneau couvre le bas de l'écran (~55 %) : le tracé est cadré dans la moitié haute, comme le site
        let latSpan = (lats.max()! - lats.min()!) * 1.3 + 0.003
        let regionLat = latSpan / 0.42
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2 - regionLat * 0.27, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: regionLat, longitudeDelta: (lons.max()! - lons.min()!) * 1.3 + 0.004)
        withAnimation(.easeInOut(duration: 0.7)) { position = .region(MKCoordinateRegion(center: center, span: span)) }
    }

    /// Haut de la carte : fermer à gauche, ma position à droite, invitation à rapprocher la carte au centre
    @ViewBuilder private func overlays(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                panel(height: height)
            }
            HStack(alignment: .top) {
                if let onClose {
                    FloatingButton(symbol: "x", label: t("map.close"), action: onClose)
                }
                Spacer()
                if model.trip == nil {
                    VStack(alignment: .trailing, spacing: 6) {
                        FloatingButton(symbol: "locateFixed", label: t("map.aroundMe"), tint: model.locating ? C.violet.opacity(0.5) : C.violet) {
                            Task {
                                if let c = await model.locate() {
                                    withAnimation(.easeInOut(duration: 0.8)) {
                                        position = .region(MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600))
                                    }
                                }
                            }
                        }
                        if model.geoDenied {
                            Text(t("map.geoDenied")).font(T.small).foregroundStyle(C.text2)
                                .frame(maxWidth: 240, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .card()
                        }
                    }
                }
            }
            .padding(12)
            if model.tooFar && model.trip == nil {
                Text(t("map.zoomIn"))
                    .font(lf(15, 600)).foregroundStyle(C.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .card()
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                    .padding(.horizontal, 68).padding(.top, 16)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Panneau du bas (stop-map.tsx du site) : filet jaune, en-tête toujours visible, contenu à hauteur de son
    /// texte jusqu'à 55 % (moyen) ou 88 % (grand) de l'écran. Poignée : glisser vers le haut l'agrandit, vers le
    /// bas le réduit ; un toucher bascule réduit ↔ moyen
    private func panel(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(C.yellow).frame(height: 4)
            VStack(alignment: .leading, spacing: 0) {
                Capsule().fill(C.line).frame(width: 40, height: 4)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .contentShape(Rectangle())
                    .onTapGesture { resize(sheet == 0 ? 1 : 0) }
                    .accessibilityElement()
                    .accessibilityLabel(t("map.resize"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { resize(sheet == 0 ? 1 : 0) }
                header
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { g in
                    let dy = g.translation.height
                    if dy < -25 { resize(dy < -160 ? 2 : min(2, sheet + 1)) }
                    else if dy > 25 { resize(dy > 160 ? 0 : max(0, sheet - 1)) }
                }
            )
            if sheet > 0 {
                // Contenu court : pas de défilement ; plus long : il défile sous l'en-tête
                ViewThatFits(in: .vertical) {
                    panelContent
                    ScrollView { panelContent }.scrollIndicators(.hidden)
                }
                .frame(maxHeight: height * (sheet == 2 ? 0.88 : 0.55) - 90, alignment: .top)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Coins du haut arrondis (18 pt, comme le site), le trait jaune suit l'arrondi
        .background(C.surface)
        .clipShape(panelShape)
        .background(panelShape.fill(C.surface).ignoresSafeArea(edges: .bottom))
        .overlay(panelShape.stroke(C.line, lineWidth: 1).ignoresSafeArea(edges: .bottom))
        .shadow(color: .black.opacity(0.3), radius: 16, y: -2)
    }

    private var panelShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18, style: .continuous)
    }

    private func resize(_ s: Int) {
        withAnimation(.easeOut(duration: 0.22)) { sheet = s }
    }

    @ViewBuilder private var header: some View {
        if let trip = model.trip {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if model.selected != nil {
                        IconButton(symbol: "chevronLeft", label: t("map.backToStop")) { withAnimation { model.closeTrip() } }
                            .padding(.leading, -12)
                    }
                    if let d = trip.detail { LineBadge(line: d.train.line, small: true) }
                    Text(trip.detail?.train.headsign ?? t("map.loading"))
                        .font(lf(22, 700)).foregroundStyle(C.text).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
                // GPS : les ondes du véhicule suffisent ; on ne signale que la position estimée
                if let d = trip.detail, trip.running, d.vehiclePosition == nil {
                    Text(t("map.estimated")).font(T.tiny).foregroundStyle(C.text2)
                }
            }
        } else if let s = model.selected {
            HStack(alignment: .top, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.name).font(lf(28, 700)).foregroundStyle(C.text).lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    if !towards.isEmpty {
                        Text(t("map.towards", ["list": towards.joined(separator: ", ")]))
                            .font(T.small).foregroundStyle(C.text2).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(symbol: "x", label: t("map.close")) { withAnimation { model.select(nil) } }
                    .padding(.trailing, -12)
            }
        } else {
            Text(t("map.heading")).font(lf(32, 700)).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Sens du quai : destinations desservies (trois au plus)
    private var towards: [String] {
        guard model.selected?.quay != nil, let b = model.board else { return [] }
        return Array(b.departures.map(\.headsign).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.prefix(3))
    }

    @ViewBuilder private var panelContent: some View {
        if let trip = model.trip {
            tripPanel(trip)
        } else if model.selected != nil {
            boardPanel
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(t("map.hint")).font(T.body).foregroundStyle(C.text2)
                    .fixedSize(horizontal: false, vertical: true)
                NetworkTabs(nets: FILTER_OPERATORS, selected: model.operators) { model.setOperators($0) }
            }
            .padding(.horizontal, 16).padding(.bottom, 20)
        }
    }

    private var boardPanel: some View {
        VStack(spacing: 0) {
            Rectangle().fill(C.line).frame(height: 1)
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
                // Chargement : lignes grises à la place des départs, comme sur l'accueil
                DepartureSkeleton(rows: 4).padding(.horizontal, 12).padding(.top, 8)
            }
            if let s = model.selected {
                PanelLink(title: t("map.allDepartures")) { Router.shared.push(.stop(id: s.id, name: s.name)) }
            }
        }
    }

    /// Aperçu de la course (TrainPreview du site) : statut, véhicule et affluence, perturbations, tous les arrêts
    private func tripPanel(_ trip: MapTrip) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let d = trip.detail {
                VStack(alignment: .leading, spacing: 8) {
                    StatusCard(d: d, now: now, hasStop: trip.stopId != nil)
                    if d.train.operator_ == "sncb" || d.composition != nil {
                        if d.train.operator_ == "sncb" && d.train.mode == Mode.bus {
                            ReplacementBusCard(d: d)
                        } else {
                            CompositionCard(d: d)
                        }
                    } else if let info = d.occupancy {
                        // Pas de véhicule annoncé : encart d'affluence seul ; un toucher ouvre le signalement
                        ChipsWithOccupancy(d: d) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t("occupancy.title")).font(lf(15, 600)).foregroundStyle(C.text)
                                Text(t("occupancy.atStop", ["stop": info.stopName])).font(T.tiny).foregroundStyle(C.text2).lineLimit(1)
                            }
                            .frame(minHeight: 48)
                        }
                        .padding(14)
                        .card()
                    }
                }
                .id(OccupancyReporter.key(d))
                .padding(.horizontal, 12).padding(.top, 4)
                if !(d.alerts ?? []).isEmpty {
                    AlertsGroup(alerts: d.alerts ?? [], compact: true).padding(.top, 8)
                }
                VStack(spacing: 0) {
                    ForEach(Array(d.stops.enumerated()), id: \.offset) { i, s in
                        TimelineRow(s: s, index: i, count: d.stops.count, mode: d.train.mode,
                                    highlight: i == d.vehicleProgress?.upcoming,
                                    vehicle: VehicleOnRow.of(d.vehicleProgress, row: i, stops: d.stops))
                            .zIndex(d.vehicleProgress?.afterStop == i ? 1 : 0)
                    }
                }
                .padding(.top, 8)
                if onClose == nil {
                    PanelLink(title: t("map.tripDetails")) {
                        Router.shared.push(.course(ref: trip.ref, date: trip.date, stop: trip.stopId))
                    }
                }
            } else {
                DepartureSkeleton(rows: 5).padding(.horizontal, 12).padding(.top, 4)
            }
        }
        .padding(.bottom, 8)
    }
}

/// Lien en bas du panneau (« Tous les départs… », « Détails de la course ») : violet, filet au-dessus
private struct PanelLink: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(lf(16, 600))
                LucideIcon(name: "chevronRight", size: 18, tint: C.violet)
            }
            .foregroundStyle(C.violet)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(C.line).frame(height: 1) }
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
            .background(bg, in: shapeXs)
            .overlay(shapeXs.stroke(selected ? C.text : Color.black.opacity(0.35), lineWidth: selected ? 2 : 1))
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
        let gps = d.vehiclePosition != nil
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
