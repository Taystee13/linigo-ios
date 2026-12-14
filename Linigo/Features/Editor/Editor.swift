import SwiftUI
import Security
import Observation

/* ── Mode éditeur : encart sous le véhicule de chaque bus, tram et métro (numéro publié par l'opérateur,
   numéro peint, matériel et équipements connus), correction directe du matériel d'un véhicule TEC et de la
   fiche d'un matériel, signalement d'une erreur. Activé dans Réglages avec un code éditeur personnel,
   vérifié par l'API (`x-editor-token`) et gardé dans le trousseau. ── */

/// Équipements d'une fiche de matériel, dans l'ordre de l'encart : clé de l'API et libellé (traductions du site)
struct EquipmentField {
    let key: String
    let label: String
}

let EDITOR_EQUIPMENT: [EquipmentField] = [
    ("heating", "composition.heating"), ("airConditioning", "composition.ac"), ("powerSockets", "composition.sockets"),
    ("usbPorts", "composition.usb"), ("wifi", "composition.wifi"), ("passengerInfoScreens", "composition.infoScreens"),
    ("toilets", "composition.toilets"), ("accessibleToilet", "composition.accessibleToilet"), ("luggage", "composition.luggage"),
    ("strollers", "composition.strollers"), ("levelBoarding", "composition.levelBoarding"),
    ("wheelchairSpaces", "composition.wheelchairArea"), ("bikeSpaces", "composition.bikeArea"),
].map { EquipmentField(key: $0.0, label: $0.1) }

/// Choix d'un équipement dans la fiche : oui, non, inconnu (valeur, libellé)
private let EQUIPMENT_OPTIONS: [(String?, String)] = [("yes", "app.editor.yes"), ("no", "app.editor.no"), (nil, "app.editor.unknown")]

/// Places fauteuil et vélo : nombre, true (présentes) ou null
private let COUNT_KEYS: Set<String> = ["wheelchairSpaces", "bikeSpaces"]

@MainActor @Observable
final class EditorMode {
    static let shared = EditorMode()

    /// Encart affiché (le code reste gardé quand on le masque)
    private(set) var enabled: Bool
    /// Nom de l'éditeur renvoyé par l'API (signe les corrections)
    private(set) var name: String?
    private(set) var token: String?
    /// Matériels TEC connus, chargés à la première correction
    private(set) var models: [RollingStockModel] = []

    var active: Bool { enabled && token != nil }

    private init() {
        let saved = Keychain.read("editorToken")
        enabled = saved != nil && UserDefaults.standard.bool(forKey: "editorMode")
        token = saved
        name = UserDefaults.standard.string(forKey: "editorName")
    }

    /// Vérifie le code auprès de l'API puis active le mode éditeur. Rend le code d'erreur de l'API si refusé.
    func unlock(_ code: String) async -> String? {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return "editor_unauthorized" }
        do {
            let s = try await Api.shared.editorSession(token: code)
            Keychain.write("editorToken", code)
            token = code
            name = s.name
            UserDefaults.standard.set(s.name, forKey: "editorName")
            setEnabled(true)
            return nil
        } catch {
            return (error as? ApiError)?.code ?? "error"
        }
    }

    func setEnabled(_ on: Bool) {
        enabled = on && token != nil
        UserDefaults.standard.set(enabled, forKey: "editorMode")
    }

    /// Oublie le code (désactive le mode éditeur sur ce téléphone)
    func forget() {
        Keychain.delete("editorToken")
        UserDefaults.standard.removeObject(forKey: "editorName")
        token = nil
        name = nil
        models = []
        setEnabled(false)
    }

    func loadModels(force: Bool = false) async throws {
        guard let token, force || models.isEmpty else { return }
        models = try await Api.shared.editorModels(token: token)
    }

    func model(_ id: String?) -> RollingStockModel? { id.flatMap { i in models.first { $0.id == i } } }

    /// Code refusé par l'API (révoqué) : le mode éditeur se ferme
    func handle(_ code: String) {
        if code == "editor_unauthorized" { forget() }
    }

    static func message(_ code: String) -> String {
        switch code {
        case "editor_unauthorized": t("app.editor.codeInvalid")
        case "network": t("app.feedback.offline")
        case "unknown_model": t("app.editor.unknownModel")
        case "database_unavailable": t("app.editor.saveLater")
        default: t("app.editor.error")
        }
    }
}

/// Trousseau iOS : code éditeur (jamais dans UserDefaults)
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "be.linigo.editor", kSecAttrAccount as String: key]
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ key: String, _ value: String) {
        delete(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        _ = SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(_ key: String) {
        _ = SecItemDelete(query(key) as CFDictionary)
    }
}

// MARK: - Encart sous le véhicule

/// Encart du mode éditeur : ce que l'opérateur publie, ce que linigo en déduit, et les actions
struct EditorCard: View {
    let d: TrainDetailResponse
    /// Recharge la course après une correction (le matériel affiché change)
    let onChanged: () async -> Void
    @State private var sheet: EditorSheetKind?

    private var v: VehicleRecord? { d.vehicle }
    private var unit: JSONValue? { d.composition?.units?.first }
    private var isTec: Bool { d.train.operator_ == "tec" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                LucideIcon(name: "code", size: 18, tint: C.violet)
                Text(t("app.editor.cardTitle")).font(lf(15, 700)).foregroundStyle(C.violet)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let n = EditorMode.shared.name {
                    Text(n).font(T.tiny).foregroundStyle(C.text2)
                }
            }

            VStack(spacing: 0) {
                row(t("app.editor.published"), v?.published.map(String.init), mono: true, missing: t("app.editor.notPublished"))
                if let id = v?.vehicleId { row(t("app.editor.realtimeId"), id, mono: true) }
                if v?.published != nil {
                    row(t("app.editor.painted"), v?.painted.map(String.init), mono: true,
                        highlight: v?.painted != v?.published)
                }
                if let r = v?.region {
                    row(t("app.editor.region"), [r, v?.sector].compactMap { $0 }.joined(separator: " · "))
                }
                row(t("app.editor.line"), v?.line ?? d.train.line.shortName)
                row(t("app.editor.model"), modelLabel, missing: t("app.editor.noModel"))
                row(t("app.editor.source"), t("app.editor.source_\(v?.modelSource ?? "unknown")"))
            }
            .padding(.top, 8)

            if unit?["model"] != nil { equipmentGrid.padding(.top, 10) }

            HStack(spacing: 8) {
                if isTec, v?.editable == true {
                    OutlineButton(title: t("app.editor.fixVehicle"), icon: "fileText") { sheet = .vehicle }
                }
                if isTec, v?.modelId != nil {
                    OutlineButton(title: t("app.editor.fixModel"), icon: "list") { sheet = .model(v?.modelId) }
                }
            }
            .padding(.top, 12)
            OutlineButton(title: t("app.editor.report"), icon: "flag") { sheet = .report }
                .padding(.top, 8)
            if !isTec {
                Text(t("app.editor.reportOnly")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            } else if v?.editable != true {
                Text(t("app.editor.waitNumber")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(border: C.violet.opacity(0.6))
        .sheet(item: $sheet) { kind in
            Group {
                switch kind {
                case .vehicle: EditorVehicleSheet(d: d, onDone: done)
                case let .model(id): EditorModelSheet(modelId: id, onDone: { _ in Task { await done() } })
                case .report: EditorReportSheet(d: d)
                }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func done() async {
        sheet = nil
        await onChanged()
    }

    private var modelLabel: String? {
        guard let name = unit?["model"]?["name"]?.string else { return v?.modelId }
        return [name, v?.modelId].compactMap { $0 }.joined(separator: "\n")
    }

    private func row(_ label: String, _ value: String?, mono: Bool = false, missing: String = "—", highlight: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(T.small).foregroundStyle(C.text2)
                .frame(width: 118, alignment: .leading)
            Text(value ?? missing)
                .font(mono && value != nil ? lf(15, 700).monospacedDigit() : lf(15, value == nil ? 400 : 600))
                .foregroundStyle(value == nil ? C.late : highlight ? C.yellowText : C.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    /// Équipements de la fiche : oui, non ou inconnu (à compléter)
    private var equipmentGrid: some View {
        let eq = unit?["model"]?["equipment"]
        let unknown = EDITOR_EQUIPMENT.filter { eqValue(eq?[$0.key]) == nil }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(unknown == 0 ? t("app.editor.equipmentComplete") : t("app.editor.equipmentMissing", ["count": unknown]))
                .font(lf(13, 600)).foregroundStyle(unknown == 0 ? C.ok : C.late)
            FlowLayout(spacing: 6) {
                ForEach(EDITOR_EQUIPMENT, id: \.key) { e in
                    let value = eqValue(eq?[e.key])
                    HStack(spacing: 4) {
                        LucideIcon(name: value == nil ? "info" : value == "no" ? "x" : "check", size: 14,
                                   tint: value == nil ? C.late : value == "no" ? C.text2 : C.ok)
                        Text(t(e.label) + (value.flatMap { Int($0) }.map { " (\($0))" } ?? ""))
                            .font(T.tiny).foregroundStyle(value == nil ? C.late : C.text)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(C.surface2, in: square2)
                }
            }
        }
    }
}

/// Valeur d'un équipement pour l'affichage : nil inconnu, « no », « yes » ou un nombre
private func eqValue(_ v: JSONValue?) -> String? {
    guard let v else { return nil }
    switch v {
    case .bool(true): return "yes"
    case .bool(false): return "no"
    case let .number(n): return n > 0 ? String(Int(n)) : "no"
    default: return nil
    }
}

private enum EditorSheetKind: Identifiable {
    case vehicle, report
    case model(String?)

    var id: String {
        switch self {
        case .vehicle: "vehicle"
        case .report: "report"
        case let .model(m): "model-\(m ?? "new")"
        }
    }
}

// MARK: - Feuilles

/// En-tête à trait jaune des feuilles du mode éditeur
private struct SheetHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(C.yellow).frame(height: 4).padding(.top, 20)
            Text(title).font(lf(24, 700)).foregroundStyle(C.text).accessibilityAddTraits(.isHeader).padding(.top, 6)
            Text(subtitle).font(T.small).foregroundStyle(C.text2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct FieldLabel: View {
    let text: String
    var body: some View { Text(text).font(lf(15, 700)).foregroundStyle(C.text).padding(.top, 18).padding(.bottom, 6) }
}

private struct ErrorLine: View {
    let code: String
    var body: some View {
        HStack(spacing: 8) {
            LucideIcon(name: "triangleAlert", size: 18, tint: C.cancel)
            Text(EditorMode.message(code)).font(T.small).foregroundStyle(C.text)
        }
        .padding(.top, 12)
    }
}

/// Champ de saisie encadré des feuilles
private struct EditorField: View {
    let placeholder: String
    @Binding var text: String
    var numeric = false
    var multiline = false

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(C.text2), axis: multiline ? .vertical : .horizontal)
            .lineLimit(multiline ? 3...6 : 1...1)
            .keyboardType(numeric ? .numberPad : .default)
            .autocorrectionDisabled(numeric)
            .font(lf(16)).foregroundStyle(C.text).tint(C.violet)
            .padding(.horizontal, 12).padding(.vertical, 14)
            .card()
    }
}

/// Correction du véhicule : matériel attribué à son numéro et numéro peint
private struct EditorVehicleSheet: View {
    let d: TrainDetailResponse
    let onDone: () async -> Void
    private var editor: EditorMode { .shared }
    @State private var query = ""
    @State private var selected: String?
    @State private var painted = ""
    @State private var note = ""
    @State private var loading = true
    @State private var saving = false
    @State private var failure: String?
    @State private var newModel = false

    private var v: VehicleRecord? { d.vehicle }

    private var filtered: [RollingStockModel] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return editor.models }
        return editor.models.filter { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
    }

    private var paintedValue: Int? { Int(painted.trimmingCharacters(in: .whitespaces)) }
    private var changed: Bool { selected != v?.modelId || (paintedValue != nil && paintedValue != v?.painted) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(
                    title: t("app.editor.fixVehicle"),
                    subtitle: t("app.editor.vehicleIntro", ["number": v?.published.map(String.init) ?? "?", "region": v?.region ?? "?"])
                )

                FieldLabel(text: t("app.editor.painted"))
                EditorField(placeholder: t("app.editor.paintedPlaceholder"), text: $painted, numeric: true)
                Text(t("app.editor.paintedHint")).font(T.tiny).foregroundStyle(C.text2).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)

                FieldLabel(text: t("app.editor.model"))
                EditorField(placeholder: t("app.editor.searchModel"), text: $query)
                if loading {
                    ProgressView().tint(C.violet).frame(maxWidth: .infinity).padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(filtered) { m in
                            let on = selected == m.id
                            Button { selected = m.id } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(m.name).font(lf(15, on ? 700 : 600)).foregroundStyle(C.text)
                                        Text(m.id).font(T.tiny).monospaced().foregroundStyle(C.text2)
                                    }
                                    Spacer(minLength: 0)
                                    if on { LucideIcon(name: "check", size: 18, tint: C.violet) }
                                }
                                .padding(.horizontal, 12).frame(minHeight: 52)
                                .background(on ? C.violet.opacity(0.12) : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                            Rectangle().fill(C.line).frame(height: 1)
                        }
                        Button { newModel = true } label: {
                            HStack(spacing: 10) {
                                LucideIcon(name: "sparkles", size: 18, tint: C.violet)
                                Text(t("app.editor.newModel")).font(lf(15, 600)).foregroundStyle(C.violet)
                                Spacer()
                            }
                            .padding(.horizontal, 12).frame(minHeight: 52).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .card()
                    .padding(.top, 8)
                }

                FieldLabel(text: t("app.editor.note"))
                EditorField(placeholder: t("app.editor.notePlaceholder"), text: $note, multiline: true)

                if let failure { ErrorLine(code: failure) }

                HStack(spacing: 8) {
                    OutlineButton(title: t("app.feedback.close"), fill: false) { Task { await onDone() } }
                    if saving {
                        ProgressView().tint(C.violet).frame(maxWidth: .infinity, minHeight: 48)
                    } else {
                        PrimaryButton(title: t("app.editor.save"), icon: "check") { save() }
                            .disabled(!changed).opacity(changed ? 1 : 0.45)
                    }
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .interactiveDismissDisabled(saving)
        .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        .task {
            selected = v?.modelId
            painted = v?.painted.map(String.init) ?? ""
            do { try await editor.loadModels() } catch { failure = (error as? ApiError)?.code ?? "error" }
            loading = false
        }
        .sheet(isPresented: $newModel) {
            EditorModelSheet(modelId: nil) { created in
                newModel = false
                if let created { selected = created.id }
            }
            .presentationDragIndicator(.visible)
        }
    }

    private func save() {
        guard let v, let published = v.published, let region = v.region, let token = editor.token else { return }
        saving = true
        failure = nil
        let paintedChange = paintedValue.flatMap { $0 != v.painted ? $0 : nil }
        let modelChange = selected != v.modelId ? selected : nil
        Task {
            do {
                _ = try await Api.shared.editorVehicle(
                    token: token, region: region, line: v.line, published: published,
                    painted: paintedChange, model: modelChange ?? (paintedChange != nil ? selected : nil),
                    note: note.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                UIAccessibility.post(notification: .announcement, argument: t("app.editor.saved"))
                await onDone()
            } catch {
                let code = (error as? ApiError)?.code ?? "error"
                editor.handle(code)
                failure = code
            }
            saving = false
        }
    }
}

/// Fiche d'un matériel : nouvelle (clé, nom, type) ou existante (équipements à compléter)
private struct EditorModelSheet: View {
    let modelId: String?
    /// Fiche enregistrée (nil : fermée sans enregistrer)
    let onDone: (RollingStockModel?) -> Void
    private var editor: EditorMode { .shared }
    @State private var id = ""
    @State private var name = ""
    @State private var kind = "bus"
    @State private var length = ""
    @State private var equipment: [String: String] = [:]
    @State private var counts: [String: String] = [:]
    @State private var note = ""
    @State private var saving = false
    @State private var failure: String?

    private var isNew: Bool { modelId == nil }
    /// Clé acceptée par l'API : majuscules ASCII, chiffres et tirets simples
    private var cleanId: String {
        let folded = id.folding(options: .diacriticInsensitive, locale: nil).uppercased()
        let parts = folded.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(parts.joined(separator: "-").prefix(40))
    }
    private var ready: Bool { !cleanId.isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetHeader(title: t(isNew ? "app.editor.newModel" : "app.editor.fixModel"),
                            subtitle: t(isNew ? "app.editor.newModelIntro" : "app.editor.modelIntro"))

                if isNew {
                    FieldLabel(text: t("app.editor.modelName"))
                    EditorField(placeholder: "Bus Mercedes-Benz Citaro (C2)", text: $name)
                        .onChange(of: name) { old, new in
                            // Clé proposée d'après le nom, tant qu'elle n'a pas été modifiée à la main
                            if id.isEmpty || id == suggestedId(old) { id = suggestedId(new) }
                        }
                    FieldLabel(text: t("app.editor.modelId"))
                    EditorField(placeholder: "CITARO-C2", text: $id)
                        .textInputAutocapitalization(.characters)
                    Text(cleanId.isEmpty ? " " : cleanId).font(T.tiny).monospaced().foregroundStyle(C.text2).padding(.top, 4)
                } else {
                    FieldLabel(text: t("app.editor.modelName"))
                    EditorField(placeholder: "", text: $name)
                    Text(modelId ?? "").font(T.tiny).monospaced().foregroundStyle(C.text2).padding(.top, 4)
                }

                FieldLabel(text: t("app.editor.kind"))
                HStack(spacing: 8) {
                    kindTile("bus", label: t("app.editor.kindBus"))
                    kindTile("multiple-unit", label: t("app.editor.kindTram"))
                }

                FieldLabel(text: t("app.editor.length"))
                EditorField(placeholder: "12", text: $length, numeric: true)

                FieldLabel(text: t("app.editor.equipment"))
                VStack(spacing: 0) {
                    ForEach(EDITOR_EQUIPMENT, id: \.key) { e in
                        equipmentRow(e.key, label: t(e.label))
                        Rectangle().fill(C.line).frame(height: 1)
                    }
                }
                .card()

                FieldLabel(text: t("app.editor.note"))
                EditorField(placeholder: t("app.editor.notePlaceholder"), text: $note, multiline: true)

                if let failure { ErrorLine(code: failure) }

                HStack(spacing: 8) {
                    OutlineButton(title: t("app.feedback.close"), fill: false) { onDone(nil) }
                    if saving {
                        ProgressView().tint(C.violet).frame(maxWidth: .infinity, minHeight: 48)
                    } else {
                        PrimaryButton(title: t("app.editor.save"), icon: "check") { save() }
                            .disabled(!ready).opacity(ready ? 1 : 0.45)
                    }
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .interactiveDismissDisabled(saving)
        .task { await prefill() }
    }

    private func suggestedId(_ s: String) -> String {
        let words = s.folding(options: .diacriticInsensitive, locale: nil).uppercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.filter { $0 != "BUS" && $0 != "TRAM" }
        return words.prefix(4).joined(separator: "-")
    }

    private func prefill() async {
        guard let modelId else { return }
        if editor.models.isEmpty { try? await editor.loadModels() }
        guard let m = editor.model(modelId) else { return }
        id = m.id
        name = m.name
        kind = m.kind == "bus" ? "bus" : "multiple-unit"
        length = m.lengthMeters.map { $0.truncatingRemainder(dividingBy: 1) == 0 ? String(Int($0)) : String($0) } ?? ""
        for e in EDITOR_EQUIPMENT {
            guard let value = m.equipment[e.key] else { continue }
            switch value {
            case .bool(true): equipment[e.key] = "yes"
            case .bool(false): equipment[e.key] = "no"
            case let .number(n):
                equipment[e.key] = n > 0 ? "yes" : "no"
                if n > 0 { counts[e.key] = String(Int(n)) }
            default: break
            }
        }
    }

    private func kindTile(_ value: String, label: String) -> some View {
        let on = kind == value
        return Button { kind = value } label: {
            Text(label).font(lf(15, on ? 700 : 600)).foregroundStyle(C.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(on ? C.violet.opacity(0.14) : C.surface, in: square2)
                .overlay(square2.stroke(on ? C.violet : C.line, lineWidth: on ? 2 : 1))
                .contentShape(square2)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// Oui, non ou inconnu ; places fauteuil et vélo : nombre facultatif quand il y en a
    private func equipmentRow(_ key: String, label: String) -> some View {
        let value = equipment[key]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(label).font(lf(15, 600)).foregroundStyle(C.text).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(0..<EQUIPMENT_OPTIONS.count, id: \.self) { i in
                    let option = EQUIPMENT_OPTIONS[i]
                    let on = value == option.0
                    Button { equipment[key] = option.0 } label: {
                        Text(t(option.1)).font(lf(13, on ? 700 : 500)).foregroundStyle(on ? C.onYellow : C.text)
                            .padding(.horizontal, 10).frame(minHeight: 36)
                            .background(on ? C.yellow : C.surface2, in: square2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label) : \(t(option.1))")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            if COUNT_KEYS.contains(key) && value == "yes" {
                EditorField(placeholder: t("app.editor.count"), text: Binding(get: { counts[key] ?? "" }, set: { counts[key] = $0 }), numeric: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func save() {
        guard let token = editor.token else { return }
        saving = true
        failure = nil
        var eq: [String: Any] = [:]
        for e in EDITOR_EQUIPMENT {
            switch equipment[e.key] {
            case "yes":
                if COUNT_KEYS.contains(e.key), let n = Int(counts[e.key] ?? ""), n > 0 { eq[e.key] = n } else { eq[e.key] = true }
            case "no": eq[e.key] = COUNT_KEYS.contains(e.key) ? 0 : false
            default: eq[e.key] = NSNull()
            }
        }
        let len = Double(length.replacingOccurrences(of: ",", with: "."))
        let key = isNew ? cleanId : (modelId ?? cleanId)
        Task {
            do {
                let m = try await Api.shared.editorModel(
                    token: token, id: key, name: name.trimmingCharacters(in: .whitespaces), kind: kind,
                    lengthMeters: len, equipment: eq, note: note.trimmingCharacters(in: .whitespacesAndNewlines)
                )
                try? await editor.loadModels(force: true)
                UIAccessibility.post(notification: .announcement, argument: t("app.editor.saved"))
                onDone(m)
            } catch {
                let code = (error as? ApiError)?.code ?? "error"
                editor.handle(code)
                failure = code
            }
            saving = false
        }
    }
}

/// Signalement d'une erreur ou d'une information manquante : part dans les retours de la bêta, avec tout
/// ce que l'encart affiche (sans capture d'écran)
private struct EditorReportSheet: View {
    let d: TrainDetailResponse
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var sending = false
    @State private var sent = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if sent {
                    VStack(spacing: 12) {
                        LucideIcon(name: "circleCheck", size: 52, tint: C.ok)
                        Text(t("app.feedback.sent")).font(lf(19, 700)).foregroundStyle(C.text)
                        PrimaryButton(title: t("app.feedback.close")) { dismiss() }.padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    SheetHeader(title: t("app.editor.report"), subtitle: t("app.editor.reportIntro"))
                    FieldLabel(text: t("app.editor.reportWhat"))
                    EditorField(placeholder: t("app.editor.reportPlaceholder"), text: $message, multiline: true)
                    Text(context).font(T.tiny).monospaced().foregroundStyle(C.text2).padding(.top, 12)
                        .fixedSize(horizontal: false, vertical: true)
                    if let failure {
                        HStack(spacing: 8) {
                            LucideIcon(name: "triangleAlert", size: 18, tint: C.cancel)
                            Text(FeedbackReporter.message(failure)).font(T.small).foregroundStyle(C.text)
                        }
                        .padding(.top, 12)
                    }
                    HStack(spacing: 8) {
                        OutlineButton(title: t("app.feedback.close"), fill: false) { dismiss() }
                        if sending {
                            ProgressView().tint(C.violet).frame(maxWidth: .infinity, minHeight: 48)
                        } else {
                            let ready = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            PrimaryButton(title: t("app.feedback.send"), icon: "mail") { send() }
                                .disabled(!ready).opacity(ready ? 1 : 0.45)
                        }
                    }
                    .padding(.top, 18)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(C.bg.ignoresSafeArea())
        .interactiveDismissDisabled(sending)
    }

    /// Ce que l'encart affiche, joint au message
    private var context: String {
        let v = d.vehicle
        let parts: [(String, String?)] = [
            ("course", "\(d.train.ref) \(d.train.serviceDate)"),
            ("operator", d.train.operator_), ("mode", d.train.mode), ("line", v?.line ?? d.train.line.shortName),
            ("region", v?.region), ("sector", v?.sector), ("vehicleId", v?.vehicleId),
            ("published", v?.published.map(String.init)), ("painted", v?.painted.map(String.init)),
            ("model", v?.modelId), ("source", v?.modelSource),
        ]
        return parts.compactMap { k, val in val.map { "\(k)=\($0)" } }.joined(separator: " ")
    }

    private func send() {
        sending = true
        failure = nil
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await Api.shared.sendFeedback(
                    kind: "problem", message: "[Véhicule] \(text)\n\n\(context)", email: nil,
                    screen: "vehicle \(context)", osVersion: "iOS \(UIDevice.current.systemVersion)", screenshotJpeg: nil
                )
                sent = true
                UIAccessibility.post(notification: .announcement, argument: t("app.feedback.sent"))
            } catch {
                failure = (error as? ApiError)?.code ?? "error"
            }
            sending = false
        }
    }
}

// MARK: - Réglages

/// Groupe « Mode éditeur » des réglages : code à saisir la première fois, puis interrupteur
struct EditorSettings: View {
    private var editor: EditorMode { .shared }
    @State private var code = ""
    @State private var checking = false
    @State private var failure: String?
    @State private var asking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: Binding(get: { editor.enabled || asking }, set: { on in
                if on && editor.token == nil { asking = true } else { asking = false; editor.setEnabled(on) }
            })) {
                HStack(spacing: 12) {
                    LucideIcon(name: "code", size: 20, tint: C.text).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("app.editor.settingsToggle")).font(lf(16, 600)).foregroundStyle(C.text)
                        Text(editor.name.map { t("app.editor.settingsSignedAs", ["name": $0]) } ?? t("app.editor.settingsDescription"))
                            .font(T.tiny).foregroundStyle(C.text2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .tint(C.yellow)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(minHeight: 52)

            if asking && editor.token == nil {
                Rectangle().fill(C.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("", text: $code, prompt: Text(t("app.editor.codePlaceholder")).foregroundStyle(C.text2))
                        .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .font(lf(16)).foregroundStyle(C.text).tint(C.violet)
                        .padding(.horizontal, 12).frame(minHeight: 48)
                        .background(C.surface2, in: square2)
                        .submitLabel(.go)
                        .onSubmit(unlock)
                    if let failure {
                        Text(EditorMode.message(failure)).font(T.small).foregroundStyle(C.cancel)
                    }
                    if checking {
                        ProgressView().tint(C.violet).frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        PrimaryButton(title: t("app.editor.codeCheck"), icon: "check", action: unlock)
                            .disabled(code.isEmpty).opacity(code.isEmpty ? 0.45 : 1)
                    }
                }
                .padding(14)
            }

            if editor.token != nil {
                Rectangle().fill(C.line).frame(height: 1)
                Button { editor.forget() } label: {
                    HStack(spacing: 12) {
                        LucideIcon(name: "x", size: 20, tint: C.cancel).frame(width: 24)
                        Text(t("app.editor.forget")).font(lf(16, 600)).foregroundStyle(C.text)
                        Spacer()
                    }
                    .padding(.horizontal, 14).frame(minHeight: 52).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sensoryFeedback(.success, trigger: editor.token != nil) { _, new in new }
    }

    private func unlock() {
        guard !code.isEmpty, !checking else { return }
        checking = true
        failure = nil
        Task {
            failure = await editor.unlock(code)
            checking = false
            if failure == nil {
                code = ""
                asking = false
            }
        }
    }
}
