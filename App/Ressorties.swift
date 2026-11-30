import SwiftUI
import UserNotifications
import BackgroundTasks
import CoreLocation
import MapKit

// MARK: Base des ressorties (serveur personnel)
struct Ville: Codable, Hashable, Identifiable {
    var loc: Int, nom: String, n: Int, dates: [String]
    var id: Int { loc }
    /// « Paris 5e arrondissement » → « Paris »
    var base: String { nom.replacing(/\s\d+(er|e|ème) arrondissement/, with: "") }
}
struct Reprise: Codable, Hashable {
    var tmdb: Int?, ac: Int?, acs: [Int]?, titre: String?, sortie: String?, affiche: String?, chaines: [String]?, lu: Int?, villes: [Ville]?
    /// Arrondissements regroupés sous leur ville, sans les dates passées
    var lieux: [Ville] {
        let t = Jour.cine(.now)
        var parLoc: [Int: Ville] = [:]   // version longue et version normale : mêmes villes réunies
        for v in villes ?? [] {
            var v = v; v.dates = v.dates.filter { $0 >= t }
            if let o = parLoc[v.loc] { v.n = max(v.n, o.n); v.dates = v.dates.isEmpty || o.dates.isEmpty ? [] : Array(Set(v.dates + o.dates)) }
            parLoc[v.loc] = v
        }
        let l = Array(parLoc.values)
        let noms = Set(l.map(\.nom))
        var out: [Ville] = []
        for v in l.filter({ $0.base == $0.nom || !noms.contains($0.base) }).sorted(by: { $0.loc > $1.loc }) {   // numéro négatif : indépendants
            if v.loc < 0, let i = out.firstIndex(where: { Match.plat($0.base) == Match.plat(v.base) }) {
                if !out[i].dates.isEmpty { out[i].dates = Array(Set(out[i].dates + v.dates)).sorted() }
            } else { var w = v; w.dates.sort(); if v.loc < 0 { w.nom = v.nom.localizedCapitalized }; out.append(w) }
        }
        return out
    }
    var film: Film? { tmdb.map { Film(id: $0, title: titre ?? "", release: sortie ?? "", poster: affiche) } }
}
/// Horaires gardés par la base : salles AlloCiné lues hier ou aujourd’hui, indépendants sur plusieurs semaines
struct Horaires: Codable {
    struct S: Codable { var id: String, nom: String?, adr: String?, h: [String] }
    struct I: Codable { var id: String, cine: Int, nom: String?, ville: String?, adr: String?, lat: Double?, lon: Double?, d: String, v: String?, u: String? }
    var salles: [S], ind: [I]
    private static func fin(_ d: Date, _ r: Int?) -> Date? { r.map { d.addingTimeInterval(Double($0) * 60) } }
    /// Cinéma indépendant ramené à celui de la liste AlloCiné quand il est au même endroit
    private static func cinema(_ i: I) -> Cinema {
        let at = Salles.villes[Match.plat(i.ville ?? "")], p = CLLocationCoordinate2D(latitude: i.lat ?? at?.latitude ?? 46.6, longitude: i.lon ?? at?.longitude ?? 2.4)
        if i.lat != nil, let c = Salles.search("", near: p, max: 1).first, Salles.km(c, p) < 0.25 { return c }
        return Cinema(id: "ind-\(i.cine)", name: i.nom ?? "Cinéma", address: (i.adr ?? "").trimmingCharacters(in: .whitespaces) + " " + (i.ville ?? ""), lat: p.latitude, lon: p.longitude)
    }
    func rows(_ runtime: Int?) -> [Pres.Row] {
        var out: [Pres.Row] = []
        for s in salles {
            let l = s.h.compactMap { x -> Seance? in
                let p = x.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard let d = Jour.local(p[0]) else { return nil }
                return Seance(id: "b-" + s.id + x, start: d, end: Self.fin(d, runtime), version: p.count > 1 && p[1] == "VO" ? "VOST" : "VF", formats: [], url: nil, label: "")
            }
            let c = Salles.parID[s.id] ?? Cinema(id: s.id, name: s.nom ?? "Cinéma", address: s.adr ?? "", lat: 46.6, lon: 2.4)
            if !l.isEmpty { out = Pres.fusion(out, [.init(cinema: c, seances: l)]) }
        }
        for (_, g) in Dictionary(grouping: ind, by: \.cine) {
            let c = Self.cinema(g[0])
            if out.contains(where: { $0.cinema.id == c.id }) { out.removeAll { $0.cinema.id == c.id } }   // la programmation du cinéma va plus loin
            let l = g.compactMap { x -> Seance? in
                guard let d = Jour.local(x.d) else { return nil }
                return Seance(id: "i-" + x.id, start: d, end: Self.fin(d, runtime), version: x.v == "VERSION_ORIGINAL" || x.v?.hasPrefix("VERSION_ORIGINAL_S") == true ? "VOST" : "VF", formats: [], url: x.u.flatMap { $0.hasPrefix("https://") ? $0 : nil }, label: "")
            }
            if !l.isEmpty { out.append(.init(cinema: c, seances: l.sorted { $0.start < $1.start })) }
        }
        return out
    }
}
@MainActor @Observable final class Registre {
    static let shared = Registre()
    private(set) var films: [Int: Reprise] = [:]
    private(set) var ready = false
    /// Ajoutée à l’app livrée ou saisie dans les réglages, jamais dans le dépôt public
    static var base: URL? {
        let saisie = UserDefaults.standard.string(forKey: "serveur")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let pack = Bundle.main.url(forResource: "serveur", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let h = (saisie.isEmpty ? pack : saisie).replacingOccurrences(of: "https://", with: "")
        return h.isEmpty ? nil : URL(string: "https://" + h)
    }
    private func get<T: Decodable>(_ path: String, ttl: Double, as: T.Type) async -> T? {
        guard !TMDB.demo, let u = Self.base?.appending(path: path) else { return nil }
        let key = "srv:" + path, old = Disk.read(key)
        if let old, old.age < ttl, let v = try? JSONDecoder().decode(T.self, from: old.data) { return v }
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.setValue("mon-cine-perso/1.0", forHTTPHeaderField: "User-Agent")
        if let (d, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200, let v = try? JSONDecoder().decode(T.self, from: d) { Disk.write(key, d); return v }
        return old.flatMap { try? JSONDecoder().decode(T.self, from: $0.data) }
    }
    private struct Liste: Decodable { var films: [Reprise] }
    private struct Titre: Decodable { var ac: Int, titre: String }
    func load(fresh: Bool = false) async {
        guard let l = await get("ressorties", ttl: fresh ? 0 : 1800, as: Liste.self) else { return }
        var d: [Int: Reprise] = [:]
        for f in l.films { if let i = f.tmdb { d[i] = f } }
        films = d; ready = true
    }
    func reprise(_ f: Film) async -> Reprise? {
        guard !f.tv else { return nil }
        if let r = await get("film/\(f.id)", ttl: 600, as: Reprise.self), r.tmdb != nil { films[f.id] = r; return r }
        return films[f.id]
    }
    func horaires(_ f: Film, _ ac: Int?, _ runtime: Int?) async -> [Pres.Row] {
        guard !f.tv else { return [] }
        let h = await get("horaires/\(f.id)" + (ac.map { "/\($0)" } ?? ""), ttl: 900, as: Horaires.self)
        return h?.rows(runtime) ?? []
    }
    func vider() { films = [:]; ready = false }
    /// Numéro AlloCiné : base, films en salles, puis Wikidata
    func allocine(_ f: Film, _ original: String) async -> Int? {
        if let a = films[f.id]?.ac { return a }
        if !Affiche.old(f), let l = await get("affiche", ttl: 43200, as: [Titre].self), let t = l.first(where: { Match.same([f.title, original], [$0.titre]) }) { return t.ac }
        guard !TMDB.demo else { return nil }
        let key = "wd:\(f.id)"
        if let o = Disk.read(key), o.age < 7 * 86400 { return String(data: o.data, encoding: .utf8).flatMap { Int($0) } }
        var c = URLComponents(string: "https://query.wikidata.org/sparql")!
        c.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "query", value: "SELECT ?a WHERE { ?f wdt:P4947 \"\(f.id)\"; wdt:P1265 ?a } LIMIT 1")]
        var r = URLRequest(url: c.url!, timeoutInterval: 8)
        r.setValue("mon-cine-perso/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200, let j = (try? JSONSerialization.jsonObject(with: d)) as? J else { return nil }
        let b = (j["results"] as? J)?["bindings"] as? [J]
        let v = (b?.first?["a"] as? J)?["value"] as? String
        Disk.write(key, Data((v ?? "").utf8))
        return v.flatMap { Int($0) }
    }
    private struct Num: Decodable { var tmdb: Int? }
    /// Fiche AlloCiné → numéro TMDB : la base d’abord, puis Wikidata
    func tmdb(ac: Int, base: Bool = false) async -> Int? {
        if let n = await get("ac/\(ac)", ttl: 86400, as: Num.self)?.tmdb { return n }
        guard !base, !TMDB.demo else { return nil }
        let key = "wda:\(ac)"
        if let o = Disk.read(key), o.age < 7 * 86400 { return String(data: o.data, encoding: .utf8).flatMap { Int($0) } }
        var c = URLComponents(string: "https://query.wikidata.org/sparql")!
        c.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "query", value: "SELECT ?t WHERE { ?f wdt:P1265 \"\(ac)\"; wdt:P4947 ?t } LIMIT 1")]
        var r = URLRequest(url: c.url!, timeoutInterval: 8)
        r.setValue("mon-cine-perso/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200, let j = (try? JSONSerialization.jsonObject(with: d)) as? J else { return nil }
        let v = ((((j["results"] as? J)?["bindings"] as? [J])?.first?["t"] as? J)?["value"] as? String)
        Disk.write(key, Data((v ?? "").utf8))
        return v.flatMap { Int($0) }
    }
    /// Seuls des numéros de films partent au serveur
    func suivre(_ ids: [Int]) async {
        guard !TMDB.demo, !ids.isEmpty, let u = Self.base?.appending(path: "suivre") else { return }
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: ["ids": ids])
        _ = try? await URLSession.shared.data(for: r)
    }
    /// Ressorties en cours, la plus proche d’abord
    func proches(_ p: CLLocationCoordinate2D) -> [(Film, Ville, Double)] {
        var l: [(Film, Ville, Double)] = []
        for r in films.values {
            guard let f = r.film, !f.title.isEmpty, Affiche.old(f), let v = Salles.proche(r.lieux, p) else { continue }
            l.append((f, v.0, v.1))
        }
        return l.sorted { $0.2 < $1.2 }
    }
}
extension Salles {
    static let villes: [String: CLLocationCoordinate2D] = {
        var s: [String: (Double, Double, Double)] = [:]
        for c in all { let k = Match.plat(c.city); let o = s[k] ?? (0, 0, 0); s[k] = (o.0 + c.lat, o.1 + c.lon, o.2 + 1) }
        return s.mapValues { CLLocationCoordinate2D(latitude: $0.0 / $0.2, longitude: $0.1 / $0.2) }
    }()
    static let noms: [String] = Array(Set(all.map(\.city))).filter { !$0.isEmpty }.sorted()
    static let parID: [String: Cinema] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    static func km(_ nom: String, _ p: CLLocationCoordinate2D) -> Double {
        guard let c = villes[Match.plat(nom)] else { return 9999 }
        return km(Cinema(id: "", name: "", address: "", lat: c.latitude, lon: c.longitude), p)
    }
    static func proche(_ l: [Ville], _ p: CLLocationCoordinate2D) -> (Ville, Double)? { l.map { ($0, km($0.base, p)) }.min { $0.1 < $1.1 } }
    static func triees(_ l: [Ville], _ p: CLLocationCoordinate2D) -> [(Ville, Double)] { l.map { ($0, km($0.base, p)) }.sorted { $0.1 < $1.1 } }
}

// MARK: Zone et alertes
struct Zone: Codable, Hashable {
    var favoris = true, nom = "", lat = 45.764, lon = 4.8357, km = 30.0
    var point: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}
extension Store {
    func dansZone(_ v: Ville) -> Bool {
        if s.zone.favoris { return cinemas.contains { Match.plat($0.city) == Match.plat(v.base) || Salles.km(v.base, .init(latitude: $0.lat, longitude: $0.lon)) < 4 } }
        return Salles.km(v.base, s.zone.point) <= s.zone.km
    }
    /// Films suivis : la cloche, et tous les coups de cœur assez anciens pour ressortir
    var suivis: [Film] {
        var vus = Set<Int>()
        return (s.alertes + s.likes.filter { !$0.tv && Affiche.old($0) && !s.muets.contains($0.id) }).filter { vus.insert($0.id).inserted }
    }
    func alerte(_ id: Int) -> Bool { s.alertes.contains { $0.id == id } || (liked(id) && !s.muets.contains(id)) }
    func alerter(_ f: Film) {
        if alerte(f.id) { withAnimation(.bouncy) { s.alertes.removeAll { $0.id == f.id }; if liked(f.id) { s.muets.insert(f.id) } }; Haptic.tap(); return }
        withAnimation(.bouncy) { s.muets.remove(f.id); if !liked(f.id) { s.alertes.insert(f, at: 0) } }
        Haptic.ok()
        say(s.zone.favoris && cinemas.isEmpty ? "Choisis ta zone dans les réglages" : "Tu seras prévenu de sa ressortie")
        surveiller(f)
    }
    func surveiller(_ f: Film) {
        guard !TMDB.demo else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await Registre.shared.suivre([f.id])
            await Veille.run(self)
        }
    }
}
/// Montre les notifications même app ouverte ; un toucher ouvre la fiche
final class Avis: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Avis()
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let i = r.notification.request.content.userInfo["film"] as? Int
        await MainActor.run { if let i, let f = Store.shared.suivis.first(where: { $0.id == i }) { Store.shared.ouvrir = f } }
    }
}
@MainActor enum Veille {
    nonisolated static let id = "fr.cyprdu.moncine.veille"
    static func planifier() {
        guard !Store.shared.suivis.isEmpty else { return }
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = .now.addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(r)
    }
    private static var enCours = false
    private(set) static var derniere = Date.distantPast
    static func run(_ store: Store) async {
        let suivis = store.suivis
        guard !TMDB.demo, !enCours, !suivis.isEmpty else { return }
        enCours = true; derniere = .now; defer { enCours = false }
        let ids = suivis.map(\.id)
        for i in stride(from: 0, to: min(ids.count, 600), by: 60) { await Registre.shared.suivre(Array(ids[i..<min(i + 60, ids.count)])) }
        await Registre.shared.load(fresh: true)
        var actifs = Set<String>(), neufs: [(film: Film, lieux: [String], date: String?)] = []
        for f in suivis {
            guard let r = Registre.shared.films[f.id] else { continue }
            var lieux: [String] = [], date: String?
            for v in r.lieux where store.dansZone(v) {
                let k = "\(f.id)|\(v.loc)"
                actifs.insert(k)
                if store.s.prevenus.contains(k) { continue }
                var lieu = v.nom
                let acs = ([r.ac].compactMap { $0 } + (r.acs ?? [])).prefix(3)
                if store.s.zone.favoris, !acs.isEmpty {   // l’un de ses cinémas, et pas seulement sa ville
                    lieu = await Registre.shared.horaires(f, r.ac, nil).first { store.isCinema($0.cinema.id) && Match.plat($0.cinema.city) == Match.plat(v.base) }?.cinema.name ?? ""
                    if lieu.isEmpty, v.loc > 0 {
                        for ac in acs where lieu.isEmpty {
                            lieu = (try? await AlloCine.shared.pres(ac, v.loc, v.dates.first ?? Jour.cine(.now), runtime: nil))?.rows.first { store.isCinema($0.cinema.id) }?.cinema.name ?? ""
                        }
                    }
                    if lieu.isEmpty { actifs.remove(k); continue }
                }
                lieux.append(lieu); store.s.prevenus.insert(k)
                if let d = v.dates.first { date = min(date ?? d, d) }
            }
            if !lieux.isEmpty { neufs.append((f, lieux, date)) }
        }
        await prevenir(neufs)
        // Ville quittée : une prochaine ressortie préviendra de nouveau
        if Registre.shared.ready {
            let ids = Set(suivis.map(\.id))
            let garde = store.s.prevenus.filter { k in actifs.contains(k) || !(Int(k.split(separator: "|").first ?? "").map { ids.contains($0) && Registre.shared.films[$0]?.lu != nil } ?? false) }
            if garde != store.s.prevenus { store.s.prevenus = garde }
        }
    }
    /// Une notification par film, ou une seule quand beaucoup ressortent d’un coup
    private static func prevenir(_ l: [(film: Film, lieux: [String], date: String?)]) async {
        func envoyer(_ id: String, _ titre: String, _ texte: String, _ film: Int?) async {
            let n = UNMutableNotificationContent()
            n.title = titre; n.body = texte; n.sound = .default
            if let film { n.userInfo = ["film": film] }
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: n, trigger: nil))
        }
        if l.count > 4 {
            await envoyer("ressorties", "\(l.count) films que tu suis sont au cinéma", l.prefix(8).map(\.film.title).joined(separator: ", ") + (l.count > 8 ? "…" : ""), nil)
        } else {
            for x in l { await envoyer("ressortie-\(x.film.id)", "\(x.film.title) ressort au cinéma", Array(Set(x.lieux)).sorted().prefix(3).joined(separator: ", ") + (x.date.map { ", " + Jour.jolie($0, long: true).lowercased() } ?? ""), x.film.id) }
        }
    }
}
struct ZonePicker: View {
    @Environment(Store.self) private var store
    @Environment(Position.self) private var pos
    @State private var pick = false
    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 16) {
            Picker("Surveiller", selection: $store.s.zone.favoris.animation(.snappy)) { Text("Mes cinémas").tag(true); Text("Un périmètre").tag(false) }.pickerStyle(.segmented)
            if store.s.zone.favoris {
                Text(store.cinemas.isEmpty ? "Aucun cinéma choisi" : store.cinemas.map(\.name).joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    Button { pick = true } label: { Label(store.s.zone.nom.isEmpty ? "Choisir une ville" : store.s.zone.nom, systemImage: "mappin.and.ellipse").lineLimit(1) }
                    Button("Ma position", systemImage: "location.fill") { pos.ask(); ici() }
                }.buttonStyle(.glass).font(.subheadline)
                Map(position: .constant(cadre), interactionModes: []) {
                    MapCircle(center: store.s.zone.point, radius: store.s.zone.km * 1000).foregroundStyle(Color.or.opacity(0.22)).stroke(Color.or, lineWidth: 2)
                }.frame(height: 190).clipShape(.rect(cornerRadius: 18)).allowsHitTesting(false)
                HStack { Slider(value: $store.s.zone.km, in: 5...150, step: 5); Text("\(Int(store.s.zone.km)) km").font(.headline).monospacedDigit().frame(width: 74, alignment: .trailing) }
            }
        }
        .onChange(of: pos.here?.latitude) { if !store.s.zone.favoris { ici() } }
        .sheet(isPresented: $pick) { CityPicker { n, c in store.s.zone.nom = n; store.s.zone.lat = c.latitude; store.s.zone.lon = c.longitude } }
    }
    private var cadre: MapCameraPosition { .region(MKCoordinateRegion(center: store.s.zone.point, latitudinalMeters: store.s.zone.km * 2500, longitudinalMeters: store.s.zone.km * 2500)) }
    private func ici() { if let h = pos.here { store.s.zone.nom = "Ma position"; store.s.zone.lat = h.latitude; store.s.zone.lon = h.longitude } }
}
struct ZoneView: View {
    @Environment(Store.self) private var store
    var body: some View {
        @Bindable var store = store
        Form {
            Section { ZonePicker().padding(.vertical, 6) } footer: { Text("Tu es prévenu quand un film suivi ressort dans cette zone. L’iPhone vérifie de temps en temps en arrière-plan, et à chaque ouverture de l’app.") }
            Section {
                if store.suivis.isEmpty { Text("Mets un cœur à un film, ou touche la cloche sur sa fiche.").foregroundStyle(.secondary) }
                ForEach(store.suivis) { f in HStack(spacing: 12) { Poster(path: f.poster, title: f.title, width: 40, size: 185); VStack(alignment: .leading) { Text(f.title).font(.headline); Text(f.year).font(.caption).foregroundStyle(.secondary) } } }
                    .onDelete { a in let l = store.suivis; for i in a { store.alerter(l[i]) } }
            } header: { Text("Films suivis (\(store.suivis.count))") } footer: { Text("Tes coups de cœur sont suivis tout seuls. Glisse vers la gauche pour en retirer un des alertes.") }
        }
        .navigationTitle("Alertes de ressortie").navigationBarTitleDisplayMode(.inline)
    }
}
struct CityPicker: View {
    let done: (String, CLLocationCoordinate2D) -> Void
    @State private var q = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            let w = Match.plat(q), l = w.isEmpty ? ["Lyon", "Paris", "Marseille", "Toulouse", "Lille", "Bordeaux", "Nantes", "Nice", "Strasbourg", "Rennes", "Montpellier", "Grenoble"] : Array(Salles.noms.filter { Match.plat($0).hasPrefix(w) }.prefix(40))
            List(l, id: \.self) { n in Button(n) { if let c = Salles.villes[Match.plat(n)] { Haptic.pick(); done(n, c); dismiss() } } }
                .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always), prompt: "Ville")
                .navigationTitle("Ville").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer", systemImage: "xmark") { dismiss() } } }
        }
    }
}

// MARK: Séances d’un film autour d’une ville, en une seule demande
struct Pres: Codable {
    struct Row: Codable, Hashable { var cinema: Cinema, seances: [Seance] }
    var rows: [Row] = [], next: String?, pages = 1, at = Date.now
    /// Même cinéma dans les deux listes : séances réunies
    static func fusion(_ a: [Row], _ b: [Row]) -> [Row] {
        var out = a
        for r in b {
            if let i = out.firstIndex(where: { $0.cinema.id == r.cinema.id }) {
                out[i].seances = (out[i].seances + r.seances.filter { s in !out[i].seances.contains { $0.id == s.id || ($0.start == s.start && $0.version.prefix(2) == s.version.prefix(2)) } }).sorted { $0.start < $1.start }
            } else { out.append(r) }
        }
        return out
    }
}
extension AlloCine {
    func pres(_ movie: Int, _ loc: Int, _ day: String, page n: Int = 1, runtime: Int?) async throws -> Pres {
        let key = "ac3:\(movie):\(loc):\(day):\(n)"
        if let o = Disk.read(key), o.age < 3 * 3600, let p = try? JSONDecoder().decode(Pres.self, from: o.data) { return p }
        let j = try await fetch("showtimes/movie-\(movie)/near-\(loc)/d-\(day)/p-\(n)/")
        guard let l = j["results"] as? [J] else { throw Oops("Le format d’AlloCiné a changé") }
        var out = Pres()
        out.next = (j["nextDate"] as? String).map { String($0.prefix(10)) }
        out.pages = (j["pagination"] as? J)?["totalPages"] as? Int ?? 1
        for x in l {
            guard let t = x["theater"] as? J, let id = t["internalId"] as? String else { continue }
            var seen = Set<String>(), s: [Seance] = []
            for (g, a) in ((x["showtimes"] as? J) ?? [:]).sorted(by: { ($0.key.contains("_") ? 0 : 1, $0.key) < ($1.key.contains("_") ? 0 : 1, $1.key) }) {
                for e in a as? [J] ?? [] { if let z = Self.seance(e, g, runtime), seen.insert(z.id).inserted { s.append(z) } }
            }
            let lo = t["location"] as? J, city = lo?["city"] as? String ?? "", at = Salles.villes[Match.plat(city)]
            let c = Salles.parID[id] ?? Cinema(id: id, name: t["name"] as? String ?? "Cinéma", address: [lo?["address"] as? String, [lo?["zip"] as? String, city].compactMap { $0 }.joined(separator: " ")].compactMap { $0 }.joined(separator: " "), lat: at?.latitude ?? 46.6, lon: at?.longitude ?? 2.4)
            if !s.isEmpty { out.rows.append(.init(cinema: c, seances: s.sorted { $0.start < $1.start })) }
        }
        if let d = try? JSONEncoder().encode(out) { Disk.write(key, d) }
        return out
    }
    /// Villes où un film passe, lues sur sa page publique
    func villes(_ movie: Int) async -> [Ville] {
        let key = "acv:\(movie)"
        if let o = Disk.read(key), o.age < 12 * 3600, let l = try? JSONDecoder().decode([Ville].self, from: o.data) { return l }
        guard !TMDB.demo, pauseFinie, let u = URL(string: "https://www.allocine.fr/seance/film-\(movie)/") else { return [] }
        var r = URLRequest(url: u, timeoutInterval: 14)
        r.setValue("mon-cine-perso/1.0", forHTTPHeaderField: "User-Agent")
        guard let (d, res) = try? await URLSession.shared.data(for: r), (res as? HTTPURLResponse)?.statusCode == 200, let h = String(data: d, encoding: .utf8) else { return [] }
        var out: [Int: Ville] = [:]
        for m in h.matches(of: /data-localization="([^"]+)"[^>]*>\s*[^<]*<span class="light">\((\d+)\)/) {
            let t = String(m.1).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
            guard let j = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? J, let i = j["id"] as? Int, let n = j["value"] as? String else { continue }
            out[i] = Ville(loc: i, nom: n, n: Int(m.2) ?? 1, dates: [])
        }
        let l = Array(out.values)
        if let d = try? JSONEncoder().encode(l) { Disk.write(key, d) }
        if let m = h.firstMatch(of: /<title>\s*Séances du film (.+?) - AlloCiné/) {
            Disk.write("act:\(movie)", Data(String(m.1).replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&amp;", with: "&").utf8))
        }
        return l
    }
    func titre(_ movie: Int) async -> String? {
        if Disk.read("act:\(movie)") == nil { _ = await villes(movie) }
        return Disk.read("act:\(movie)").flatMap { String(data: $0.data, encoding: .utf8) }
    }
    func lieu(_ nom: String) async throws -> Int? {
        let key = "acl:" + nom
        if let o = Disk.read(key) { return String(data: o.data, encoding: .utf8).flatMap { Int($0) } }
        guard let q = nom.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        let j = try await fetch("localization_city/\(q)")
        let l = (((j["values"] as? J)?["cities"] as? [J]) ?? []).compactMap { $0["node"] as? J }
        let i = (l.first { Match.plat($0["name"] as? String ?? "") == Match.plat(nom) } ?? l.first)?["id"] as? Int
        if let i { Disk.write(key, Data(String(i).utf8)) }
        return i
    }
}
struct FilmSeances: View {
    let film: Film, original: String, runtime: Int?
    var reprise: Reprise? = nil
    @Environment(Store.self) private var store
    @Environment(Position.self) private var pos
    @State private var ac: Int?
    @State private var looked = false
    @State private var lieu: Ville?
    @State private var day = Jour.cine(.now)
    @State private var ver = ""
    @State private var rows: [Pres.Row] = []
    @State private var next: String?
    @State private var err: String?
    @State private var busy = true
    @State private var retry = 0
    @State private var auto = true
    @State private var pick = false
    @State private var tout = false
    @State private var base: [Pres.Row] = []
    @State private var sup: [Ville] = []
    @State private var noms: [Int: String] = [:]
    private var ancien: Bool { Affiche.old(film) }
    /// Fiche AlloCiné du film, puis celles de ses autres versions
    private var acs: [Int] {
        var vus = Set<Int>()
        return ([ac].compactMap { $0 } + (reprise?.acs ?? []) + Alias.lire(film.id)).filter { vus.insert($0).inserted }
    }
    /// Ce que la base connaît ce jour-là autour de la ville choisie
    private var gardees: [Pres.Row] {
        let nom = lieu?.base ?? "", p = Salles.villes[Match.plat(nom)] ?? pos.best
        return base.compactMap { r in
            let s = r.seances.filter { $0.day == day }
            guard !s.isEmpty, Match.plat(r.cinema.city) == Match.plat(nom) || Salles.km(r.cinema, p) < 25 else { return nil }
            return .init(cinema: r.cinema, seances: s)
        }
    }
    private var toutes: [Pres.Row] {
        rows + gardees.filter { g in !rows.contains { r in
            if r.cinema.id == g.cinema.id { return true }
            let a = Match.plat(r.cinema.name), b = Match.plat(g.cinema.name)
            return Salles.km(r.cinema, .init(latitude: g.cinema.lat, longitude: g.cinema.lon)) < 6 && (a.contains(b) || b.contains(a))
        } }
    }
    private var villes: [(Ville, Double)] { Salles.triees((reprise?.lieux).flatMap { $0.isEmpty ? nil : $0 } ?? sup, pos.best) }
    /// Villes proposées d’emblée : celles à moins de 120 km, sinon les trois plus proches
    private var chips: [(Ville, Double)] { let p = villes.filter { $0.1 < 120 }; return Array((p.isEmpty ? villes : p).prefix(p.isEmpty ? 3 : 8)) }
    var body: some View {
        let shown = toutes.map { ($0.cinema, garde($0.seances, ver)) }.filter { !$0.1.isEmpty }.sorted { (store.isCinema($0.0.id) ? 0 : 1, Salles.km($0.0, pos.best)) < (store.isCinema($1.0.id) ? 0 : 1, Salles.km($1.0, pos.best)) }
        let known = lieu?.dates ?? []
        VStack(alignment: .leading, spacing: 14) {
            if looked && acs.isEmpty && base.isEmpty && villes.isEmpty { CinemasSeances(film: film, original: original) } else {
                if !villes.isEmpty { carte }
                DayStrip(day: Binding { day } set: { auto = false; day = $0 }, only: known.isEmpty ? nil : known)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        if villes.isEmpty { Chip(text: lieu?.nom ?? "Autour de moi", icon: "location.fill") { pick = true } }
                        ForEach(chips, id: \.0.loc) { v, k in Chip(text: v.nom + (k < 900 ? " · \(Int(k.rounded())) km" : ""), on: lieu?.loc == v.loc) { choisir(v) } }
                        if let l = lieu, !chips.contains(where: { $0.0.loc == l.loc }), !villes.isEmpty { Chip(text: l.nom, on: true) {} }
                        if villes.count > chips.count { Chip(text: "Toutes les villes · \(villes.count)", icon: "list.bullet") { tout = true } }
                    }.padding(.horizontal, 18)
                }.scrollIndicators(.hidden).scrollClipDisabled()
                HStack(spacing: 8) {
                    Chip(text: "Tout", on: ver.isEmpty) { ver = "" }; Chip(text: "VF", on: ver == "VF") { ver = "VF" }; Chip(text: "VO", on: ver == "VO") { ver = "VO" }
                    Spacer()
                    Button { store.actualiser() } label: { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold)).frame(width: 36, height: 36) }
                        .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).disabled(busy).accessibilityLabel("Actualiser les horaires")
                }.padding(.horizontal, 18)
                ForEach(shown, id: \.0.id) { c, s in
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink(value: Route.cinema(c)) { CinemaLine(cinema: c) }.buttonStyle(.plain).disabled(c.id.hasPrefix("ind-")).padding(.horizontal, 14)
                        Slots(seances: s, cinema: c, title: film.title, poster: film.poster, filmID: film.id, acID: ac ?? 0)
                    }.padding(.vertical, 14).surface().padding(.horizontal, 18)
                }
                if busy { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 22).fill(.white.opacity(0.07)).frame(height: 140).modifier(Shimmer()) }.padding(.horizontal, 18) }
                if let err, shown.isEmpty { Note(text: err, icon: "exclamationmark.triangle") { retry += 1 }.padding(.horizontal, 18) }
                else if !busy && shown.isEmpty {
                    VStack(spacing: 12) {
                        Text(toutes.isEmpty ? "Aucune séance \(Jour.jolie(day).lowercased()) autour de \(lieu?.nom ?? "toi")" : "Plus de séance dans cette version").font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                        if let n = next, n > day { Button("Voir \(Jour.jolie(n, long: true).lowercased())") { day = n }.buttonStyle(.glass) }
                    }.frame(maxWidth: .infinity).card().padding(.horizontal, 18)
                }
                if ancien && looked && !(villes.isEmpty && base.isEmpty) { LieuxRessortie(film: film, acs: acs, runtime: runtime, base: base, villes: villes, pres: !shown.isEmpty) { tout = true } }
            }
        }
        .task(id: reprise) {
            ac = await Registre.shared.allocine(film, original)
            base = await Registre.shared.horaires(film, ac, runtime)
            if ancien, reprise?.lieux.isEmpty ?? true, !acs.isEmpty {
                var l: [Ville] = []
                for a in acs.prefix(3) { l += await AlloCine.shared.villes(a) }
                sup = Reprise(villes: l).lieux
            }
            if lieu == nil { if let v = villes.first?.0 { choisir(v) } else { await ici() } }
            looked = true
        }
        .task(id: "\(acs)|\(lieu?.loc ?? 0)|\(day)|\(retry)|\(looked)|\(store.maj)") { await load() }
        .onChange(of: store.maj) { Task { base = await Registre.shared.horaires(film, ac, runtime) } }
        .sheet(isPresented: $pick) { CityPicker { n, _ in Task { if let i = try? await AlloCine.shared.lieu(n) { auto = true; lieu = Ville(loc: i, nom: n, n: 0, dates: []) } } } }
        .sheet(isPresented: $tout) {
            NavigationStack {
                List {
                    ForEach([("Près de toi", 0.0, 60.0), ("Dans la région", 60.0, 200.0), ("Ailleurs en France", 200.0, .infinity)], id: \.0) { t, a, b in
                        let l = villes.filter { $0.1 >= a && $0.1 < b }
                        if !l.isEmpty {
                            Section(t) {
                                ForEach(l, id: \.0.loc) { v, k in
                                    Button { choisir(v); tout = false } label: {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(v.nom).font(.body.weight(.semibold))
                                                Text(["\(v.n) cinéma\(v.n > 1 ? "s" : "")", k < 900 ? "\(Int(k.rounded())) km" : nil].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            if let d = v.dates.first { Text("dès " + Jour.jolie(d).lowercased()).font(.caption.weight(.semibold)).foregroundStyle(Color.or) }
                                            if lieu?.loc == v.loc { Image(systemName: "checkmark").foregroundStyle(Color.or) }
                                        }.contentShape(.rect)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("\(villes.count) villes").navigationBarTitleDisplayMode(.inline)
            }.presentationDetents([.medium, .large])
        }
    }
    /// Résumé : villes concernées, la plus proche et la prochaine date
    private var carte: some View {
        let v = villes[0], near = store.dansZone(v.0) || v.1 < 30
        return HStack(spacing: 14) {
            Image(systemName: near ? "mappin.circle.fill" : "map.fill").font(.title).foregroundStyle(near ? .green : Color.or)
            VStack(alignment: .leading, spacing: 3) {
                Text(near ? "Près de toi : \(v.0.nom)" : "Au plus près : \(v.0.nom)" + (v.1 < 900 ? ", à \(Int(v.1.rounded())) km" : "")).font(.headline)
                Text(["\(villes.count) ville\(villes.count > 1 ? "s" : "")", v.0.dates.first.map { "dès " + Jour.jolie($0, long: true).lowercased() }, reprise?.chaines.flatMap { $0.isEmpty ? nil : $0.joined(separator: ", ") }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.card().padding(.horizontal, 18)
    }
    private func choisir(_ v: Ville) { auto = true; rows = []; next = nil; lieu = v; if let d = v.dates.first { day = d } else { day = Jour.cine(.now) } }
    private func ici() async {
        guard let n = Salles.search("", near: pos.best, max: 1).first?.city else { return }
        do { if let i = try await AlloCine.shared.lieu(n) { lieu = Ville(loc: i, nom: n, n: 0, dates: []) } else { err = "Ville introuvable" } } catch { err = error.localizedDescription; busy = false }
    }
    private func load() async {
        guard !acs.isEmpty, var v = lieu else { if looked && err == nil && !acs.isEmpty { await ici() } else if looked { busy = false }; return }
        busy = true; err = nil
        defer { if !Task.isCancelled { busy = false } }
        do {
            // Ses cinémas d’abord : une version longue y porte parfois une autre fiche
            var deja: [Pres.Row] = []
            if ancien {
                for c in store.cinemas.prefix(5) where Match.plat(c.city) == Match.plat(v.base) || Salles.km(v.base, .init(latitude: c.lat, longitude: c.lon)) < 25 || Salles.km(c, pos.best) < 40 {
                    for f in (try? await AlloCine.shared.programme(c.id, day))?.films ?? [] where Match.same(title: film.title, original: original, year: Int(film.year), f) {
                        let nom = Match.etiquette(f.title, duree: f.runtime, normale: runtime)
                        if nom != nil || (ac != nil && f.movie != ac) { Alias.noter(film.id, f.movie) }
                        if let nom { noms[f.movie] = nom }
                        deja = Pres.fusion(deja, [.init(cinema: c, seances: f.seances.map { var s = $0; if let nom, s.label.isEmpty { s.label = nom }; return s })])
                    }
                }
                if Task.isCancelled { return }
                if !deja.isEmpty { withAnimation(.snappy) { rows = deja } }
            }
            if v.loc < 0 { guard let i = try await AlloCine.shared.lieu(v.base) else { return }; v.loc = i }
            var toutes = deja, suite: String?, derniere: Error?
            for ac in acs.prefix(3) {
                do {
                    var p = try await AlloCine.shared.pres(ac, v.loc, day, runtime: runtime)
                    if Task.isCancelled { return }
                    var nom = noms[ac]
                    if nom == nil, ac != acs.first, let t = await AlloCine.shared.titre(ac) { nom = Match.etiquette(t, duree: nil, normale: nil) }
                    if let nom { noms[ac] = nom; p.rows = p.rows.map { r in var r = r; r.seances = r.seances.map { var s = $0; if s.label.isEmpty { s.label = nom }; return s }; return r } }
                    toutes = Pres.fusion(toutes, p.rows)
                    if let n = p.next, n > day { suite = min(suite ?? n, n) }
                    var n = 2
                    while n <= min(p.pages, 4) {
                        let total = p.pages
                        p = try await AlloCine.shared.pres(ac, v.loc, day, page: n, runtime: runtime)
                        if Task.isCancelled { return }
                        if let nom = noms[ac] { p.rows = p.rows.map { r in var r = r; r.seances = r.seances.map { var s = $0; if s.label.isEmpty { s.label = nom }; return s }; return r } }
                        toutes = Pres.fusion(toutes, p.rows)
                        p.pages = total; n += 1
                    }
                } catch is CancellationError { return } catch { derniere = error }
            }
            // Rien ce jour-là : on saute seul à la prochaine date annoncée
            if auto, gardees.allSatisfy({ garde($0.seances, "").isEmpty }), toutes.allSatisfy({ garde($0.seances, "").isEmpty }), let n = suite { auto = false; day = n; return }
            auto = false
            withAnimation(.snappy) { rows = toutes; next = suite }
            if toutes.isEmpty, let derniere { throw derniere }
        } catch is CancellationError {} catch { if !Task.isCancelled { err = error.localizedDescription } }
    }
}

/// Où le film ressort en France : cinémas et adresses, du plus proche au plus lointain
struct LieuxRessortie: View {
    let film: Film, acs: [Int], runtime: Int?, base: [Pres.Row], villes: [(Ville, Double)]
    var pres = false
    var listeVilles: () -> Void = {}
    @Environment(Store.self) private var store
    @Environment(Position.self) private var pos
    @Environment(\.openURL) private var openURL
    @State private var plus: [Pres.Row] = []
    @State private var lues: Set<Int> = []
    @State private var enCours: Set<Int> = []
    @State private var tout = false
    private var cinemas: [(Cinema, Date)] {
        Pres.fusion(base, plus).compactMap { r in r.seances.map(\.start).filter { $0 > .now }.min().map { (r.cinema, $0) } }
            .sorted { Salles.km($0.0, pos.best) < Salles.km($1.0, pos.best) }
    }
    private func couverte(_ v: Ville) -> Bool { lues.contains(v.loc) || cinemas.contains { Match.plat($0.0.city) == Match.plat(v.base) } }
    /// Seuls les cinémas à portée sont listés ; le reste de la France tient dans la liste des villes
    private static let portee = 150.0
    var body: some View {
        let l = cinemas.filter { Salles.km($0.0, pos.best) < Self.portee }, loin = villes.filter { $0.1 >= Self.portee }.count
        VStack(alignment: .leading, spacing: 12) {
            if !l.isEmpty {
                HStack { Text("Cinémas près de toi").font(.title3.bold()); Spacer(); Text("\(l.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
                VStack(spacing: 0) {
                    ForEach(Array((tout ? l : Array(l.prefix(5))).enumerated()), id: \.element.0.id) { i, x in
                        if i > 0 { Divider().opacity(0.3) }
                        ligne(x.0, x.1)
                    }
                    if l.count > 5 { Button(tout ? "Réduire" : "Voir les \(l.count) cinémas") { Haptic.tap(); withAnimation(.snappy) { tout.toggle() } }.font(.subheadline.weight(.semibold)).padding(14) }
                }.surface()
            } else if villes.contains(where: { $0.1 < Self.portee }) && !enCours.isEmpty {
                HStack(spacing: 10) { ProgressView(); Text("Recherche des cinémas proches…").font(.subheadline).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).card()
            }
            if villes.count > 1 || loin > 0 {
                Button { Haptic.tap(); listeVilles() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "map").font(.title3).foregroundStyle(Color.or).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ressort dans \(villes.count) ville\(villes.count > 1 ? "s" : "")").font(.subheadline.weight(.semibold))
                            Text(loin > 0 ? "dont \(loin) à plus de \(Int(Self.portee)) km" : "toutes à moins de \(Int(Self.portee)) km").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }.padding(14).contentShape(.rect)
                }.buttonStyle(.plain).surface()
            }
        }.padding(.horizontal, 18).padding(.top, 8)
        .task(id: "\(acs)|\(villes.count)|\(base.count)|\(pres)") {
            // Adresses des cinémas des villes proches seulement
            for (v, _) in villes.filter({ $0.1 < Self.portee && !couverte($0.0) }).prefix(pres ? 1 : 3) { if Task.isCancelled { return }; await lire(v) }
        }
    }
    private func ligne(_ c: Cinema, _ d: Date) -> some View {
        let k = Salles.km(c, pos.best)
        return HStack(spacing: 10) {
            NavigationLink(value: Route.cinema(c)) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) { Text(c.name).font(.subheadline.weight(.semibold)); if store.isCinema(c.id) { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(Color.or) } }
                    if !c.address.trimmingCharacters(in: .whitespaces).isEmpty { Text(c.address).font(.caption).foregroundStyle(.secondary) }
                    Text(Jour.jolie(Jour.cine(d)) + " à " + Jour.heure(d) + (k < 900 ? " · \(Int(k.rounded())) km" : "")).font(.caption.weight(.medium)).foregroundStyle(Color.or)
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).disabled(c.id.hasPrefix("ind-"))
            Button { if let q = (c.name + " " + c.address).addingPercentEncoding(withAllowedCharacters: .alphanumerics), let u = URL(string: "https://maps.apple.com/?q=" + q) { openURL(u) } } label: { Image(systemName: "map.fill").frame(width: 40, height: 40) }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("Plan")
        }.padding(14)
    }
    private func lire(_ v: Ville) async {
        guard !lues.contains(v.loc), !enCours.contains(v.loc) else { return }
        enCours.insert(v.loc); defer { enCours.remove(v.loc) }
        var out: [Pres.Row] = [], bon = false
        for ac in acs.prefix(2) {
            guard let loc = v.loc > 0 ? v.loc : (try? await AlloCine.shared.lieu(v.base)) ?? nil else { continue }
            guard var p = try? await AlloCine.shared.pres(ac, loc, v.dates.first ?? Jour.cine(.now), runtime: runtime) else { continue }
            if p.rows.allSatisfy({ garde($0.seances, "").isEmpty }), let n = p.next, let q = try? await AlloCine.shared.pres(ac, loc, n, runtime: runtime) { p = q }
            bon = true; out = Pres.fusion(out, p.rows)
        }
        guard bon else { if !Task.isCancelled { store.say("AlloCiné demande une pause, réessaie dans une minute") }; return }
        withAnimation(.snappy) { plus = Pres.fusion(plus, out); lues.insert(v.loc) }
    }
}
