import Foundation

/// MacCPC's Top 25: what to look out in the loft. It's a guide, not a
/// shop: each lights up when your own copy of it is in the library.
struct Classic: Identifiable, Hashable {
    let rank: Int
    let title: String
    let year: Int
    let publisher: String
    let genre: String
    let blurb: String
    let hue: Double
    var id: Int { rank }

    static func matching(title: String) -> Classic? {
        let plain = { (s: String) in s.lowercased().replacingOccurrences(of: #"\((side|disc|disk|tape|part).*"#, with: "", options: .regularExpression).replacingOccurrences(of: "^the ", with: "", options: .regularExpression).filter { $0.isLetter || $0.isNumber || $0 == "+" } }
        let t = plain(title)
        return all.first { plain($0.title) == t }
    }

    static let all: [Classic] = [
        .init(rank: 1, title: "Gryzor", year: 1987, publisher: "Ocean", genre: "Run and gun", blurb: "Konami’s Contra in all but name, and for many the best arcade conversion the CPC had: big, bright sprites that nobody would take for a Spectrum’s.", hue: 0.03),
        .init(rank: 2, title: "Get Dexter", year: 1986, publisher: "ERE Informatique", genre: "Arcade adventure", blurb: "Crafton and Xunk explore a futuristic research centre. A French game of rooms full of gadgets and mischief, in glorious colour.", hue: 0.12),
        .init(rank: 3, title: "Head Over Heels", year: 1987, publisher: "Ocean", genre: "Arcade adventure", blurb: "Jon Ritman and Bernie Drummond’s masterpiece: two creatures, each with half of what’s needed, and hundreds of rooms.", hue: 0.55),
        .init(rank: 4, title: "Renegade", year: 1987, publisher: "Imagine", genre: "Beat ’em up", blurb: "Subway platforms, bikers and a kick to the back. The CPC version was the one to have.", hue: 0.98),
        .init(rank: 5, title: "Sorcery+", year: 1985, publisher: "Virgin and Amsoft", genre: "Arcade adventure", blurb: "Fly about freeing sorcerers. The game on the shop’s demonstration machine, and the reason some people bought one.", hue: 0.78),
        .init(rank: 6, title: "Elite", year: 1986, publisher: "Firebird", genre: "Space trading", blurb: "Eight galaxies in 64K. Trade, fight, and eventually learn to dock.", hue: 0.6),
        .init(rank: 7, title: "Batman", year: 1986, publisher: "Ocean", genre: "Arcade adventure", blurb: "Before Head Over Heels, the same two authors sent Batman through 150 rooms looking for bits of the Batcraft.", hue: 0.66),
        .init(rank: 8, title: "R-Type", year: 1988, publisher: "Electric Dreams", genre: "Shoot ’em up", blurb: "The Bydo Empire, slowly. Not the CPC’s finest hour technically, but still R-Type.", hue: 0.48),
        .init(rank: 9, title: "Rick Dangerous", year: 1989, publisher: "Firebird", genre: "Platform", blurb: "A boulder, a hat, and traps you can only learn about by dying in them.", hue: 0.09),
        .init(rank: 10, title: "Prince of Persia", year: 1990, publisher: "Domark", genre: "Platform", blurb: "An hour to save the princess. Astonishingly smooth for the machine.", hue: 0.11),
        .init(rank: 11, title: "Chase H.Q.", year: 1989, publisher: "Ocean", genre: "Driving", blurb: "Let’s go, Mr Driver. Ram the suspect off the road in four colours’ worth of Porsche.", hue: 0.0),
        .init(rank: 12, title: "Spindizzy", year: 1986, publisher: "Electric Dreams", genre: "Puzzle", blurb: "Paul Shirley’s spinning top, GERALD, on a huge isometric landscape against the clock.", hue: 0.33),
        .init(rank: 13, title: "Barbarian", year: 1987, publisher: "Palace", genre: "Fighting", blurb: "Swordplay, a sorcerer in the audience, and the famous spinning move.", hue: 0.05),
        .init(rank: 14, title: "Exolon", year: 1987, publisher: "Hewson", genre: "Run and gun", blurb: "Raffaele Cecco’s exoskeleton marches from screen to screen, blowing up everything in reach.", hue: 0.86),
        .init(rank: 15, title: "Cybernoid", year: 1988, publisher: "Hewson", genre: "Shoot ’em up", blurb: "Cecco again: flip-screen shooting so colourful it could have been made for this machine.", hue: 0.9),
        .init(rank: 16, title: "Bomb Jack", year: 1986, publisher: "Elite", genre: "Platform", blurb: "Glide around the Sphinx collecting bombs, ideally in the right order.", hue: 0.57),
        .init(rank: 17, title: "Arkanoid", year: 1987, publisher: "Imagine", genre: "Bat and ball", blurb: "Breakout with power-ups, and exactly as hard to stop playing.", hue: 0.63),
        .init(rank: 18, title: "Ikari Warriors", year: 1986, publisher: "Elite", genre: "Run and gun", blurb: "Two players, a great many grenades and the odd tank.", hue: 0.28),
        .init(rank: 19, title: "Roland on the Ropes", year: 1984, publisher: "Amsoft", genre: "Platform", blurb: "Roland climbs out of a tomb full of ghosts. The best of the games starring Amstrad’s mascot, who was named after an engineer.", hue: 0.14),
        .init(rank: 20, title: "Harrier Attack", year: 1984, publisher: "Amsoft and Durell", genre: "Shoot ’em up", blurb: "It was in the box of twelve tapes that so many machines came with. Take off, bomb the island, try to land.", hue: 0.51),
        .init(rank: 21, title: "Oh Mummy", year: 1984, publisher: "Amsoft and Gem", genre: "Maze", blurb: "Also in the box: walk round every tomb, avoid the mummies, hum the tune for the rest of your life.", hue: 0.13),
        .init(rank: 22, title: "Fruity Frank", year: 1984, publisher: "Kuma", genre: "Maze", blurb: "Dig, drop apples on noses, collect cherries. A CPC original, and a rather good Mr. Do!", hue: 0.95),
        .init(rank: 23, title: "Boulder Dash", year: 1984, publisher: "First Star", genre: "Puzzle", blurb: "Diamonds, dirt and falling rocks: rules so good that people still make new caves.", hue: 0.4),
        .init(rank: 24, title: "Manic Miner", year: 1984, publisher: "Software Projects", genre: "Platform", blurb: "Matthew Smith’s twenty caverns, the first great home platform game, with its air supply always running out.", hue: 0.7),
        .init(rank: 25, title: "The Great Escape", year: 1986, publisher: "Ocean", genre: "Adventure", blurb: "A prison camp that goes about its day whether you join in or not. Roll-call’s at eight; the tunnel’s behind the stove.", hue: 0.24),
    ]
}
