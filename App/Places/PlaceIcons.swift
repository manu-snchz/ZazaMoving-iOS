import SwiftUI
import UIKit

/// Iconos de las ubicaciones. Las claves son las de la app Android (nombres de Material Icons), para
/// que los ficheros KML/KMZ que exporta una se lean igual en la otra; aquí se dibujan con SF Symbols.
enum PlaceIcons {
    /// Los que se ofrecen al elegir icono, en orden.
    static let choices: [String] = [
        "bookmark", "home", "work", "school", "shopping", "restaurant", "local_cafe", "local_bar",
        "fitness", "park", "heart", "hospital", "star", "sports_soccer", "sports_basketball", "sports_tennis",
        "directions_run", "pedal_bike", "pool", "stadium", "movie", "theater_comedy", "music_note", "museum",
        "local_library", "celebration", "groups", "person", "pets", "child_care", "business_center", "computer",
        "account_balance", "local_pharmacy", "medical_services", "local_grocery_store", "checkroom", "content_cut",
        "local_parking", "local_gas_station", "directions_bus", "tram", "train", "flight", "terrain", "photo_camera",
        "flag", "push_pin",
    ]

    private static let symbols: [String: String] = [
        "bookmark": "bookmark.fill", "place": "mappin", "home": "house.fill", "house": "house.fill", "work": "briefcase.fill",
        "school": "graduationcap.fill", "shopping": "bag.fill", "restaurant": "fork.knife", "fitness": "dumbbell.fill",
        "heart": "heart.fill", "hospital": "cross.case.fill", "star": "star.fill", "sports_soccer": "soccerball",
        "sports_basketball": "basketball.fill", "sports_tennis": "tennisball.fill", "sports_volleyball": "volleyball.fill",
        "directions_run": "figure.run", "pedal_bike": "bicycle", "hiking": "figure.hiking", "stadium": "sportscourt.fill",
        "park": "tree.fill", "local_cafe": "cup.and.saucer.fill", "local_bar": "wineglass.fill", "local_pizza": "fork.knife",
        "nightlife": "party.popper.fill", "movie": "film.fill", "theaters": "film.fill", "theater_comedy": "theatermasks.fill",
        "music_note": "music.note", "headphones": "headphones", "mic": "music.mic", "piano": "pianokeys",
        "museum": "building.columns.fill", "menu_book": "books.vertical.fill", "local_library": "books.vertical.fill",
        "sports_esports": "gamecontroller.fill", "celebration": "party.popper.fill", "festival": "party.popper.fill",
        "attractions": "sparkles", "casino": "suit.club.fill", "beach_access": "beach.umbrella.fill",
        "apartment": "building.2.fill", "cottage": "house.lodge.fill", "cabin": "house.lodge.fill",
        "family_restroom": "figure.2.and.child.holdinghands", "person": "person.fill", "groups": "person.3.fill",
        "elderly": "figure.2", "child_care": "figure.and.child.holdinghands", "child_friendly": "stroller.fill",
        "pets": "pawprint.fill", "volunteer_activism": "hand.raised.fill", "business": "building.fill",
        "business_center": "briefcase.fill", "computer": "desktopcomputer", "code": "chevron.left.forwardslash.chevron.right",
        "science": "flask.fill", "draw": "paintbrush.pointed.fill", "engineering": "gearshape.2.fill",
        "construction": "hammer.fill", "factory": "building.fill", "agriculture": "leaf.fill",
        "account_balance": "building.columns.fill", "local_atm": "creditcard.fill", "local_post_office": "envelope.fill",
        "local_police": "shield.fill", "local_fire_department": "flame.fill", "gavel": "building.columns",
        "local_laundry_service": "washer.fill", "content_cut": "scissors", "build": "wrench.and.screwdriver.fill",
        "local_gas_station": "fuelpump.fill", "local_parking": "parkingsign", "ev_station": "bolt.car.fill",
        "wc": "toilet.fill", "wifi": "wifi", "church": "building.columns.fill", "mosque": "building.columns.fill",
        "synagogue": "building.columns.fill", "temple_buddhist": "building.columns.fill", "castle": "building.columns.fill",
        "directions_bus": "bus.fill", "tram": "tram.fill", "train": "train.side.front.car", "subway": "tram.tunnel.fill",
        "local_taxi": "car.fill", "directions_car": "car.fill", "two_wheeler": "scooter", "electric_scooter": "scooter",
        "directions_walk": "figure.walk", "flight": "airplane", "directions_boat": "ferry.fill",
        "local_grocery_store": "cart.fill", "storefront": "bag.fill", "local_mall": "bag.fill", "checkroom": "tshirt.fill",
        "bakery_dining": "birthday.cake.fill", "cake": "birthday.cake.fill", "lunch_dining": "takeoutbag.and.cup.and.straw.fill",
        "fastfood": "takeoutbag.and.cup.and.straw.fill", "ramen_dining": "fork.knife", "kebab_dining": "fork.knife",
        "icecream": "snowflake", "egg": "oval.fill", "wine_bar": "wineglass.fill", "sports_bar": "mug.fill",
        "liquor": "wineglass", "medical_services": "cross.case.fill", "local_pharmacy": "pills.fill",
        "vaccines": "syringe.fill", "healing": "bandage.fill", "psychology": "brain.head.profile", "spa": "leaf.fill",
        "self_improvement": "figure.mind.and.body", "pool": "figure.pool.swim", "sports_martial_arts": "figure.martial.arts",
        "sports_golf": "figure.golf", "emoji_events": "trophy.fill", "forest": "tree.fill", "nature_people": "figure.hiking",
        "local_florist": "camera.macro", "yard": "leaf.fill", "water": "drop.fill", "terrain": "mountain.2.fill",
        "landscape": "photo.fill", "wb_sunny": "sun.max.fill", "photo_camera": "camera.fill", "palette": "paintpalette.fill",
        "local_activity": "ticket.fill", "toys": "teddybear.fill", "flag": "flag.fill", "push_pin": "pin.fill",
        "lightbulb": "lightbulb.fill", "savings": "banknote.fill", "diamond": "diamond.fill", "bolt": "bolt.fill",
        "public": "globe.europe.africa.fill", "folder": "folder.fill",
    ]

    /// El símbolo SF de una clave (o una chincheta si no se conoce o no existe en esta versión de iOS).
    static func symbol(_ key: String) -> String {
        if let name = symbols[key], UIImage(systemName: name) != nil { return name }
        return "mappin"
    }

    static func titleKey(_ key: String) -> LocalizedStringKey { LocalizedStringKey("icon." + key) }

    /// Color de la chincheta en el mapa (morado, como las ubicaciones de la app Android).
    static let tint = UIColor(red: 0x7B / 255, green: 0x4F / 255, blue: 0xB8 / 255, alpha: 1)
    static var color: Color { Color(tint) }

    /// Icono dibujado para el mapa: un círculo morado con el símbolo blanco.
    static func image(for key: String, size: CGFloat = 30) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { context in
            let rect = CGRect(x: 1, y: 1, width: size - 2, height: size - 2)
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: rect)
            tint.setFill()
            context.cgContext.fillEllipse(in: rect.insetBy(dx: 2, dy: 2))
            let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.42, weight: .bold)
            let name = Self.symbol(key)
            if let glyph = UIImage(systemName: name, withConfiguration: configuration)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                let origin = CGPoint(x: (size - glyph.size.width) / 2, y: (size - glyph.size.height) / 2)
                glyph.draw(at: origin)
            }
        }
    }

    /// La chincheta del punto suelto (punto pulsado o resultado de búsqueda).
    static func pin(size: CGFloat = 40) -> UIImage {
        let configuration = UIImage.SymbolConfiguration(pointSize: size * 0.8, weight: .bold)
        let base = UIImage(systemName: "mappin.circle.fill", withConfiguration: configuration)?
            .withTintColor(UIColor.systemRed, renderingMode: .alwaysOriginal)
        return base ?? image(for: "place", size: size)
    }
}
