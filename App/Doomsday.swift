import SwiftUI

/// Compte à rebours vers Avengers : Doomsday et les films conseillés par Marvel avant sa sortie
enum Doomsday {
    static let id = 1003596
    /// Dans l’ordre conseillé ; Loki est une série (numéro négatif)
    static let liste = [36657, 36658, 1771, 24428, 299536, 299534, -84958, 566525, 634649, 505642, 822119, 533535, 453395, 986056, 617126]
    static let fond = URL(string: "https://image.tmdb.org/t/p/original/h4Y3gOi9ne9vr8Vum9gUtcFI397.jpg")
    static let logo = URL(string: "https://disney.images.edge.bamgrid.com/ripcut-delivery/v2/variant/disney/4509D5F05D8B015FD2A5FC07135EBD58D6FCDFD533B4B2238C93F299632E86BC/trim?max=600%7C240")
    static let vert = Color(hex: 0x4DFF7A)
    static let vertSombre = Color(hex: 0x0E3B1C)
    /// Sortie en France : mercredi 16 décembre 2026
    static let sortie = Jour.local("2026-12-16T00:00") ?? .distantFuture
    /// Le rail reste deux mois après la sortie
    static var actif: Bool { Date.now < sortie.addingTimeInterval(60 * 86400) }
    static func rang(_ id: Int) -> Int? { liste.firstIndex(of: id).map { $0 + 1 } }
    static func concerne(_ id: Int) -> Bool { id == Self.id || liste.contains(id) }
    static func films() async -> [Film] {
        await withTaskGroup(of: (Int, Film?).self) { g in
            for (i, id) in ([Self.id] + liste).enumerated() {
                g.addTask {
                    let j = try? await TMDB.get((id < 0 ? "/tv/" : "/movie/") + String(abs(id)), ttl: 7 * 86400)
                    return (i, j.flatMap { TMDB.film($0) })
                }
            }
            var out: [(Int, Film)] = []
            for await (i, f) in g { if let f { out.append((i, f)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

/// Mois, jours, heures, minutes, secondes restants, dans l’esprit du compte à rebours officiel
struct Chrono: View {
    var taille: CGFloat = 30
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            let reste = max(0, Int(Doomsday.sortie.timeIntervalSince(c.date)))
            let mois = Jour.cal.dateComponents([.month], from: c.date, to: Doomsday.sortie).month ?? 0
            let debutMois = Jour.cal.date(byAdding: .month, value: max(0, mois), to: c.date) ?? c.date
            let r = max(0, Int(Doomsday.sortie.timeIntervalSince(debutMois)))
            let parts = [(max(0, mois), "MOIS"), (r / 86400, "JOURS"), (r % 86400 / 3600, "HEURES"), (r % 3600 / 60, "MINUTES"), (r % 60, "SECONDES")]
            if reste == 0 {
                Text("EN SALLES").font(.system(size: taille, weight: .semibold)).tracking(4).foregroundStyle(.white)
            } else {
                HStack(alignment: .top, spacing: taille * 0.18) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                        if i > 0 { Text(":").font(.system(size: taille, weight: .medium)).foregroundStyle(.white.opacity(0.8)) }
                        VStack(spacing: 4) {
                            Text(String(format: "%02d", p.0)).font(.system(size: taille, weight: .medium)).monospacedDigit().tracking(taille * 0.06).contentTransition(.numericText(countsDown: true))
                            Text(p.1).font(.system(size: max(7, taille * 0.24), weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.75))
                        }
                    }
                }.foregroundStyle(.white).animation(.snappy, value: reste)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sortie le " + Jour.fmt(Doomsday.sortie, "d MMMM yyyy"))
    }
}

/// Affiche bordée de vert, comme le vitrail de l’affiche
struct AfficheVerte: View {
    let film: Film
    var rang: Int?
    var largeur: CGFloat = 132
    var body: some View {
        NavigationLink(value: Route.film(film, "dd-\(film.id)")) {
            Poster(path: film.poster, title: film.title, width: largeur)
                .overlay(alignment: .bottomLeading) {
                    if let rang { Text("\(rang)").font(.system(size: 13, weight: .heavy)).foregroundStyle(.black).frame(width: 24, height: 24).background(Doomsday.vert, in: .circle).padding(7) }
                }
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Doomsday.vert, lineWidth: 2.5) }
                .shadow(color: Doomsday.vert.opacity(0.55), radius: 10)
                .modifier(ZoomSource(id: "dd-\(film.id)"))
        }.buttonStyle(Press())
    }
}

/// Rail de l’accueil : fond du film, logo, chrono et les quinze films à revoir
struct DoomsdayRail: View {
    @State private var films: [Film] = []
    var body: some View {
        let dd = films.first { $0.id == Doomsday.id }
        let liste = films.filter { $0.id != Doomsday.id }
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 14) {
                AsyncImage(url: Doomsday.logo) { i in i.resizable().scaledToFit() } placeholder: {
                    Text("COMPTE À REBOURS VERS\nAVENGERS : DOOMSDAY").font(.system(.title3, weight: .heavy)).multilineTextAlignment(.center).foregroundStyle(Doomsday.vert)
                }.frame(maxWidth: 260, maxHeight: 104)
                Text("DOOMSDAY ARRIVE").font(.system(size: 15, weight: .semibold)).tracking(3).foregroundStyle(.white)
                Chrono(taille: 26)
                if let dd { NavigationLink(value: Route.film(dd, "dd-\(dd.id)")) { Text("DÉTAILS").font(.subheadline.weight(.bold)).tracking(1.5).padding(.horizontal, 22).padding(.vertical, 12) }.buttonStyle(.glass) }
            }.frame(maxWidth: .infinity).padding(.top, 26)
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    if let dd {
                        NavigationLink(value: Route.film(dd, "dd-a-\(dd.id)")) {
                            Poster(path: dd.poster, title: dd.title, width: 132)
                                .overlay(alignment: .bottomLeading) { Text("Le " + Jour.fmt(Doomsday.sortie, "d MMM")).font(.caption2.weight(.bold)).foregroundStyle(.black).padding(.horizontal, 7).padding(.vertical, 4).background(.white, in: .rect(cornerRadius: 6)).padding(7) }
                                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1) }
                                .modifier(ZoomSource(id: "dd-a-\(dd.id)"))
                        }.buttonStyle(Press())
                    }
                    ForEach(liste) { f in AfficheVerte(film: f, rang: Doomsday.rang(f.id)) }
                }.padding(.horizontal, 18).padding(.vertical, 14)
            }.scrollIndicators(.hidden).scrollClipDisabled()
            Text("Les films conseillés par Marvel avant Doomsday, dans l’ordre").font(.caption).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 18).padding(.bottom, 20)
        }
        .background {
            ZStack {
                Doomsday.vertSombre
                AsyncImage(url: Doomsday.fond) { i in i.resizable().scaledToFill() } placeholder: { Color.clear }
                LinearGradient(colors: [.black.opacity(0.55), .black.opacity(0.25), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }.clipped()
        }
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Doomsday.vert.opacity(0.35), lineWidth: 1) }
        .padding(.horizontal, 12)
        .task { if films.isEmpty { films = await Doomsday.films() } }
    }
}

/// Bandeau de fiche : chrono pour Doomsday, rang dans la liste pour les autres
struct DoomsdayBande: View {
    let film: Film
    var body: some View {
        VStack(spacing: 12) {
            if film.id == Doomsday.id {
                Text("DOOMSDAY ARRIVE").font(.system(size: 16, weight: .semibold)).tracking(3)
                Chrono(taille: 28)
            } else if let r = Doomsday.rang(film.id) {
                Text("AVANT DOOMSDAY · \(r) / \(Doomsday.liste.count)").font(.system(size: 14, weight: .bold)).tracking(2).foregroundStyle(Doomsday.vert)
                Chrono(taille: 20)
            }
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 18)
        .background {
            ZStack {
                Doomsday.vertSombre
                AsyncImage(url: Doomsday.fond) { i in i.resizable().scaledToFill() } placeholder: { Color.clear }.opacity(0.55)
                Color.black.opacity(0.35)
            }.clipped()
        }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Doomsday.vert, lineWidth: 1.5) }
        .shadow(color: Doomsday.vert.opacity(0.35), radius: 14)
        .padding(.horizontal, 18)
    }
}
