import Foundation
import Observation

/// Détail d'une course (train-view.tsx) : flux continu `trains=ref~date~arrêt`, relecture de secours,
/// bandeau des départs de la même ligne relu chaque minute.
@Observable
@MainActor
final class CourseModel {
    var detail: TrainDetailResponse?
    var error = false
    var notFound = false
    /// Départs précédents et suivants de la même ligne à cet arrêt (moins de deux : bandeau masqué)
    var siblings: [TripSibling] = []

    private var key: String?
    private var args: (String, Int?, String?)?
    private var tasks: [Task<Void, Never>] = []
    private var lastUpdate = Date.distantPast
    private var paused = false

    func start(_ ref: String, _ date: Int?, _ stop: String?) {
        let k = CourseCache.key(ref, date, stop)
        if k == key { return }
        key = k
        args = (ref, date, stop)
        tasks.forEach { $0.cancel() }
        tasks = []
        // Course déjà lue : affichée tout de suite. Autre course du bandeau : l'ancienne reste affichée
        // jusqu'à l'arrivée de la nouvelle (pas d'écran de chargement)
        if let d = CourseCache.get(k) {
            detail = d
            error = false
            notFound = false
        }
        tasks.append(Task {
            while !Task.isCancelled {
                if let r = try? await Api.shared.trainSiblings(ref, date: date, stop: stop), key == k {
                    siblings = r.trips
                    // Départs voisins préchargés : un toucher dans le bandeau les affiche sans attente
                    if let c = r.trips.firstIndex(where: { $0.current == true }) {
                        for i in max(0, c - 2)...min(r.trips.count - 1, c + 3) where i != c {
                            CourseCache.prefetch(r.trips[i].train.ref, r.trips[i].train.serviceDate, stop)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        })
        let stream = [ref, date.map(String.init) ?? "", stop ?? ""].joined(separator: "~").trimmingCharacters(in: CharacterSet(charactersIn: "~"))
        tasks.append(Task {
            for await ev in Api.shared.live([("trains", stream)]) {
                if Task.isCancelled { break }
                guard ev.type == "train", let d = try? Api.shared.decoder.decode(TrainDetailResponse.self, from: ev.data), key == k else { continue }
                lastUpdate = Date()
                CourseCache.put(k, d)
                prefetchLinked(d, stop)
                detail = d
                error = false
            }
        })
        tasks.append(Task {
            if let d = await CourseCache.pending(k)?.value, key == k {
                lastUpdate = Date()
                detail = d
                error = false
            }
            while !Task.isCancelled {
                // Le flux est tenu pour vivant 70 s après chaque événement (comme le site)
                if -lastUpdate.timeIntervalSinceNow > 70 {
                    do {
                        let d = try await Api.shared.train(ref, date: date, stop: stop)
                        guard key == k else { return }
                        lastUpdate = Date()
                        CourseCache.put(k, d)
                        detail = d
                        error = false
                    } catch {
                        if Task.isCancelled { return }
                        notFound = (error as? ApiError)?.status == 404
                        self.error = detail == nil
                    }
                }
                let next = parseDate(detail?.nextRefreshAt)?.timeIntervalSinceNow ?? 20
                try? await Task.sleep(nanoseconds: UInt64(min(30, max(10, next)) * 1_000_000_000))
            }
        })
    }

    /// Relecture immédiate (tirer pour actualiser, retour du réseau)
    func refresh() async {
        guard let a = args, let k = key else { return }
        guard let d = try? await Api.shared.train(a.0, date: a.1, stop: a.2), key == k else { return }
        lastUpdate = Date()
        CourseCache.put(k, d)
        detail = d
        error = false
    }

    /// Même véhicule avant / après : préchargé pour s'ouvrir sans attente
    private func prefetchLinked(_ d: TrainDetailResponse, _ stop: String?) {
        for l in [d.continuesAs, d.continuedFrom].compactMap({ $0 }) {
            CourseCache.prefetch(l.train.ref, l.train.serviceDate, stop)
        }
    }

    func onBackground() {
        guard !tasks.isEmpty else { return }
        paused = true
        tasks.forEach { $0.cancel() }
        tasks = []
        key = nil
    }

    func onForeground() {
        guard paused, let a = args else { return }
        paused = false
        lastUpdate = .distantPast
        start(a.0, a.1, a.2)
    }

    func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        key = nil
    }

    /// Course touchée dans le bandeau : mise en avant tout de suite, ses infos arrivent ensuite (start).
    func select(_ s: TripSibling) {
        siblings = siblings.map { var x = $0; x.current = x.train == s.train; return x }
    }
}
