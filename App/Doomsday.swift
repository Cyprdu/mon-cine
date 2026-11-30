import SwiftUI

/// Compte à rebours vers Avengers : Doomsday et les films conseillés par Marvel avant sa sortie
enum Doomsday {
    static let id = 1003596
    /// Dans l’ordre conseillé ; Loki est une série (numéro négatif)
    static let liste = [36657, 36658, 1771, 24428, 299536, 299534, -84958, 566525, 634649, 505642, 822119, 533535, 453395, 986056, 617126]
    static let fond = URL(string: "https://image.tmdb.org/t/p/w1280/h4Y3gOi9ne9vr8Vum9gUtcFI397.jpg")
    static let logo = URL(string: "https://disney.images.edge.bamgrid.com/ripcut-delivery/v2/variant/disney/4509D5F05D8B015FD2A5FC07135EBD58D6FCDFD533B4B2238C93F299632E86BC/trim?max=600%7C240")
    /// Sortie en France : mercredi 16 décembre 2026
    static let sortie = Jour.local("2026-12-16T00:00") ?? .distantFuture
    /// Le rail reste deux mois après la sortie
    static var actif: Bool { Date.now < sortie.addingTimeInterval(60 * 86400) }
    static func rang(_ id: Int) -> Int? { liste.firstIndex(of: id).map { $0 + 1 } }
    static func concerne(_ id: Int) -> Bool { id == Self.id || liste.contains(id) }

    // MARK: Palette du vitrail : du vert de nuit au chartreuse de la lumière qui traverse le verre
    static let nuit = Color(hex: 0x06120C)
    static let foret = Color(hex: 0x123726)
    static let emeraude = Color(hex: 0x2C6643)
    static let jade = Color(hex: 0x5C9A5B)
    static let chartreuse = Color(hex: 0xB3D57A)
    static let pale = Color(hex: 0xE4F2C6)
    static let accent = Color(hex: 0x93C97A)
    /// Éclats de verre pour les bordures : jamais un aplat, toujours plusieurs verts
    static let verre: [Color] = [foret, jade, pale, emeraude, chartreuse, foret, jade, emeraude, pale.opacity(0.8), foret]
    /// Géométrique et espacée, dans l’esprit du compte à rebours officiel
    static func police(_ t: CGFloat, _ graisse: String = "Medium") -> Font { .custom("AvenirNext-" + graisse, fixedSize: t) }

    // MARK: Fiches
    @MainActor static var cache: [Int: Film] = [:]
    @MainActor static func films() async -> [Film] {
        let ids = [Self.id] + liste
        let manque = ids.filter { cache[$0] == nil }
        if !manque.isEmpty {
            await withTaskGroup(of: (Int, Film?).self) { g in
                for id in manque { g.addTask { (id, await charger(id)) } }
                for await (id, f) in g { if let f { cache[id] = f } }
            }
        }
        return ids.compactMap { cache[$0] }
    }
    @MainActor static func film(_ id: Int) async -> Film? {
        if let f = cache[id] { return f }
        let f = await charger(id)
        cache[id] = f
        return f
    }
    private static func charger(_ id: Int) async -> Film? {
        let j = try? await TMDB.get((id < 0 ? "/tv/" : "/movie/") + String(abs(id)), ttl: 7 * 86400)
        return j.flatMap { TMDB.film($0) }
    }
    /// Mois, jours, heures, minutes, secondes ; nil une fois le film sorti
    static func reste(_ d: Date) -> [Int]? {
        guard sortie > d else { return nil }
        let mois = max(0, Jour.cal.dateComponents([.month], from: d, to: sortie).month ?? 0)
        let ancre = Jour.cal.date(byAdding: .month, value: mois, to: d) ?? d
        let r = max(0, Int(sortie.timeIntervalSince(ancre)))
        return [mois, r / 86400, r % 86400 / 3600, r % 3600 / 60, r % 60]
    }
    static func jours(_ d: Date = .now) -> Int { max(0, Int((sortie.timeIntervalSince(d) / 86400).rounded(.up))) }
}

// MARK: Compte à rebours
struct Chrono: View {
    var taille: CGFloat = 30
    private static let noms = ["MOIS", "JOURS", "HEURES", "MINUTES", "SECONDES"]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            if let v = Doomsday.reste(c.date) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        if i > 0 {
                            Text(":").font(Doomsday.police(taille, "UltraLight")).foregroundStyle(Doomsday.chartreuse.opacity(0.6))
                                .frame(width: taille * 0.42).offset(y: -taille * 0.05)
                        }
                        VStack(spacing: taille * 0.2) {
                            Text(String(format: "%02d", v[i])).font(Doomsday.police(taille, "Regular")).monospacedDigit().tracking(taille * 0.05)
                                .foregroundStyle(LinearGradient(colors: [.white, Doomsday.pale], startPoint: .top, endPoint: .bottom))
                                .contentTransition(.numericText(countsDown: true))
                            Text(Self.noms[i]).font(Doomsday.police(max(7, taille * 0.25), "DemiBold")).tracking(1.3).foregroundStyle(.white.opacity(0.62))
                        }.frame(width: taille * 1.78)
                    }
                }
                .animation(.smooth(duration: 0.45), value: v)
            } else {
                Text("EN SALLES").font(Doomsday.police(taille * 0.8, "DemiBold")).tracking(taille * 0.25).foregroundStyle(Doomsday.pale)
            }
        }
        .shadow(color: .black.opacity(0.55), radius: 10, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Encore \(Doomsday.jours()) jours avant la sortie, le " + Jour.fmt(Doomsday.sortie, "d MMMM yyyy"))
    }
}

/// Titre et chrono, posés sur l’image comme sur le site officiel
struct ChronoTitre: View {
    var taille: CGFloat = 28
    var body: some View {
        VStack(spacing: taille * 0.45) {
            Text(Doomsday.reste(.now) == nil ? "DOOMSDAY EST LÀ" : "DOOMSDAY ARRIVE DANS").font(Doomsday.police(taille * 0.45, "DemiBold")).tracking(taille * 0.17)
                .foregroundStyle(Doomsday.pale.opacity(0.92))
            Chrono(taille: taille)
        }
    }
}

// MARK: Matières
/// Grain du verre, tiré une fois : quatre passes de points de lumière
struct Grain: View {
    var densite = 70.0
    var body: some View {
        Canvas { ctx, size in
            var g: UInt64 = 0x9E3779B97F4A7C15
            func alea() -> Double { g = g &* 6364136223846793005 &+ 1442695040888963407; return Double(g >> 33) / Double(1 << 31) }
            var paths = [Path](repeating: Path(), count: 4)
            for _ in 0..<Int(size.width * size.height / densite) {
                let k = min(3, Int(alea() * 4))
                paths[k].addRect(CGRect(x: alea() * size.width, y: alea() * size.height, width: 1, height: 1))
            }
            for (k, p) in paths.enumerated() { ctx.fill(p, with: .color(.white.opacity(0.025 + Double(k) * 0.025))) }
        }
        .blendMode(.overlay).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Bordure de vitrail : le plomb sombre, le verre aux reflets changeants, un liseré de lumière
struct Vitrail: ViewModifier {
    var phase = 0.0
    var rayon: CGFloat = 18
    func body(content: Content) -> some View {
        let forme = RoundedRectangle(cornerRadius: rayon, style: .continuous)
        content
            .overlay { forme.strokeBorder(Doomsday.nuit.opacity(0.92), lineWidth: 3.2) }
            .overlay { forme.inset(by: 0.6).strokeBorder(AngularGradient(colors: Doomsday.verre, center: .center, angle: .degrees(phase * 47)), lineWidth: 1.5) }
            .overlay { forme.inset(by: 2.8).strokeBorder(LinearGradient(colors: [.white.opacity(0.3), .clear, .clear, Doomsday.chartreuse.opacity(0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6) }
            .background {
                // La lumière qui passe à travers et retombe en dessous
                forme.fill(LinearGradient(colors: [Doomsday.jade, Doomsday.emeraude.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    .scaleEffect(x: 0.9, y: 0.94).offset(y: 12).blur(radius: 18).opacity(0.5)
            }
    }
}

/// Fond de la section : l’image du film fondue dans la page, teintée, éclairée, granuleuse
struct FondDoomsday: View {
    var lumiere = UnitPoint(x: 0.5, y: 0.22)
    var body: some View {
        ZStack {
            Color.clear.overlay { Pic(url: Doomsday.fond) { Doomsday.nuit } }.clipped()
            LinearGradient(colors: [Doomsday.foret.opacity(0.45), Doomsday.nuit.opacity(0.8)], startPoint: .top, endPoint: .bottom).blendMode(.multiply)
            RadialGradient(colors: [Doomsday.chartreuse.opacity(0.3), Doomsday.jade.opacity(0.1), .clear], center: lumiere, startRadius: 0, endRadius: 300).blendMode(.plusLighter)
            Ellipse().fill(Doomsday.emeraude.opacity(0.5)).frame(height: 170).blur(radius: 70)
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 40)
            Grain()
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16), .init(color: .black, location: 0.62), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: Affiches
struct AfficheVitrail: View {
    let film: Film, rang: Int
    var vu = false
    var largeur: CGFloat = 128
    var body: some View {
        NavigationLink(value: Route.film(film, "dd-\(film.id)")) {
            VStack(alignment: .leading, spacing: 10) {
                Poster(path: film.poster, title: film.title, width: largeur)
                    .overlay {
                        LinearGradient(colors: [.clear, .clear, Doomsday.nuit.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                            .clipShape(.rect(cornerRadius: 18, style: .continuous))
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(String(format: "%02d", rang)).font(Doomsday.police(largeur * 0.17, "DemiBold")).tracking(1)
                                .foregroundStyle(LinearGradient(colors: [Doomsday.pale, Doomsday.chartreuse], startPoint: .top, endPoint: .bottom))
                            if vu { Image(systemName: "checkmark").font(.system(size: largeur * 0.09, weight: .heavy)).foregroundStyle(Doomsday.pale) }
                        }.padding(.horizontal, 11).padding(.bottom, 9)
                    }
                    .modifier(Vitrail(phase: Double(rang)))
                    .modifier(ZoomSource(id: "dd-\(film.id)"))
                VStack(alignment: .leading, spacing: 2) {
                    Text(film.title).font(Doomsday.police(12.5, "DemiBold")).lineLimit(1).foregroundStyle(.white.opacity(0.92))
                    Text(film.tv ? "Série · " + film.year : film.year).font(Doomsday.police(11)).foregroundStyle(.white.opacity(0.5))
                }
            }.frame(width: largeur)
        }
        .buttonStyle(Press())
        .accessibilityLabel("\(rang) sur \(Doomsday.liste.count) : \(film.title)" + (vu ? ", vu" : ""))
    }
}

/// L’affiche du film attendu, en tête du parcours
struct AfficheDoomsday: View {
    let film: Film
    var largeur: CGFloat = 128
    var body: some View {
        NavigationLink(value: Route.film(film, "dd-a-\(film.id)")) {
            VStack(alignment: .leading, spacing: 10) {
                Poster(path: film.poster, title: film.title, width: largeur)
                    .overlay(alignment: .bottom) {
                        Text("LE " + Jour.fmt(Doomsday.sortie, "d MMM").uppercased()).font(Doomsday.police(10.5, "Bold")).tracking(1.6).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: .capsule).padding(.bottom, 10)
                    }
                    .modifier(Vitrail(phase: 0))
                    .modifier(ZoomSource(id: "dd-a-\(film.id)"))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Avengers : Doomsday").font(Doomsday.police(12.5, "DemiBold")).lineLimit(1).foregroundStyle(.white.opacity(0.92))
                    Text("J-\(Doomsday.jours())").font(Doomsday.police(11, "DemiBold")).foregroundStyle(Doomsday.chartreuse)
                }
            }.frame(width: largeur)
        }.buttonStyle(Press())
    }
}

/// Quinze traits : l’étape en cours éclairée, les films vus en jade
struct Etapes: View {
    var courant: Int?
    @Environment(Store.self) private var store
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(Doomsday.liste.enumerated()), id: \.offset) { i, id in
                let ici = courant == i + 1, vu = store.isSeen(id)
                Capsule()
                    .fill(ici ? AnyShapeStyle(LinearGradient(colors: [Doomsday.chartreuse, Doomsday.pale], startPoint: .leading, endPoint: .trailing)) : vu ? AnyShapeStyle(Doomsday.jade.opacity(0.85)) : AnyShapeStyle(.white.opacity(0.13)))
                    .frame(height: ici ? 5 : 3)
                    .shadow(color: ici ? Doomsday.chartreuse.opacity(0.6) : .clear, radius: 5)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

// MARK: Accueil
struct DoomsdayRail: View {
    @Environment(Store.self) private var store
    @State private var films: [Film] = []
    var body: some View {
        let dd = films.first { $0.id == Doomsday.id }
        let liste = films.filter { $0.id != Doomsday.id }
        let vus = Doomsday.liste.filter(store.isSeen).count
        VStack(spacing: 0) {
            VStack(spacing: 22) {
                Pic(url: Doomsday.logo, mode: .fit) {
                    Text("COMPTE À REBOURS VERS\nAVENGERS : DOOMSDAY").font(Doomsday.police(20, "Bold")).tracking(2).multilineTextAlignment(.center).foregroundStyle(Doomsday.pale)
                }
                .frame(maxWidth: 290, maxHeight: 116)
                .shadow(color: Doomsday.nuit, radius: 24)
                ChronoTitre(taille: 28)
                if let dd {
                    NavigationLink(value: Route.film(dd, "dd-h-\(dd.id)")) {
                        Text("DÉTAILS").font(Doomsday.police(13.5, "Bold")).tracking(2.4).foregroundStyle(.white).padding(.horizontal, 30).frame(height: 46)
                    }.buttonStyle(.glass)
                }
            }
            .padding(.top, 76).padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("LE PARCOURS AVANT DOOMSDAY").font(Doomsday.police(11.5, "DemiBold")).tracking(2.6).foregroundStyle(Doomsday.chartreuse)
                        Spacer(minLength: 8)
                        Text(vus > 0 ? "\(vus) sur \(Doomsday.liste.count) vus" : "\(Doomsday.liste.count) titres").font(Doomsday.police(12)).foregroundStyle(.white.opacity(0.6)).contentTransition(.numericText())
                    }
                    if vus > 0 { Etapes() }
                }.padding(.horizontal, 22)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        if let dd { AfficheDoomsday(film: dd) }
                        ForEach(liste) { f in
                            AfficheVitrail(film: f, rang: Doomsday.rang(f.id) ?? 0, vu: store.isSeen(f.id))
                                .scrollTransition(.interactive) { v, p in v.scaleEffect(p.isIdentity ? 1 : 0.94).opacity(p.isIdentity ? 1 : 0.75) }
                        }
                        if films.isEmpty { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 18).fill(Doomsday.foret.opacity(0.5)).frame(width: 128, height: 192).modifier(Shimmer()) } }
                    }
                    .padding(.horizontal, 22).padding(.top, 6).padding(.bottom, 34)
                }
                .scrollIndicators(.hidden).scrollClipDisabled()
            }
            .padding(.top, 52)
        }
        .frame(maxWidth: .infinity)
        .background { FondDoomsday() }
        .task { if films.isEmpty { films = await Doomsday.films() } }
    }
}

// MARK: Fiches
/// Sous l’en-tête : où en est le parcours, et le film suivant
struct Parcours: View {
    let film: Film
    @Environment(Store.self) private var store
    @State private var films: [Film] = []
    @State private var suivant: Film?
    var body: some View {
        let rang = Doomsday.rang(film.id), vus = Doomsday.liste.filter(store.isSeen).count
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(rang == nil ? "LE PARCOURS AVANT DOOMSDAY" : "AVANT DOOMSDAY").font(Doomsday.police(11.5, "DemiBold")).tracking(2.6).foregroundStyle(Doomsday.chartreuse)
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 60)) { c in
                    Text(Doomsday.reste(c.date) == nil ? "EN SALLES" : "J-\(Doomsday.jours(c.date))").font(Doomsday.police(12, "DemiBold")).tracking(1.5).foregroundStyle(Doomsday.pale)
                }
            }
            Etapes(courant: rang)
            if let rang {
                HStack(spacing: 10) {
                    Text("Étape \(rang) sur \(Doomsday.liste.count)" + (vus > 0 ? " · \(vus) vu\(vus > 1 ? "s" : "")" : "")).font(Doomsday.police(13)).foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 8)
                    if let s = suivant {
                        NavigationLink(value: Route.film(s, "dd-s-\(s.id)")) {
                            HStack(spacing: 6) {
                                Text("Ensuite").font(Doomsday.police(12, "DemiBold")).foregroundStyle(Doomsday.chartreuse)
                                Text(s.title).font(Doomsday.police(13, "DemiBold")).lineLimit(1).foregroundStyle(.white)
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Doomsday.chartreuse)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(films.filter { $0.id != Doomsday.id }) { f in AfficheVitrail(film: f, rang: Doomsday.rang(f.id) ?? 0, vu: store.isSeen(f.id), largeur: 104) }
                    }.padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 26)
                }
                .scrollIndicators(.hidden).scrollClipDisabled().padding(.horizontal, -22)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 22)
        .background {
            ZStack {
                LinearGradient(colors: [.clear, Doomsday.foret.opacity(0.55), Doomsday.foret.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Doomsday.jade.opacity(0.18), .clear], center: .topLeading, startRadius: 0, endRadius: 260).blendMode(.plusLighter)
                Grain()
            }
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.25), .init(color: .black, location: 0.75), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .allowsHitTesting(false)
        }
        .task(id: film.id) {
            if let rang { suivant = await Doomsday.film(rang < Doomsday.liste.count ? Doomsday.liste[rang] : Doomsday.id) }
            else { films = await Doomsday.films() }
        }
    }
}
