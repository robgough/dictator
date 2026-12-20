import Foundation

/// Cue tables for the rest of Parakeet's European languages: Dutch, the
/// Scandinavian three, Finnish, the Slavic languages, Romanian, Hungarian,
/// Greek and Catalan. Same machinery as the five in `SpokenCuesLanguages.swift`.
///
/// **Where the phrases come from.** Apple's localised "Commands for dictating
/// text on Mac" pages, with Microsoft's Word and Windows voice-typing lists as
/// a second source (and the only one where Apple's page is untranslated:
/// Hungarian, Bulgarian, Russian). A mark with no source isn't here.
///
/// **The full-stop word is the risky one.** "punt", "pont" (Hungarian for
/// "exactly"), "točka", "punct", "точка" are everyday words; "Pont most",
/// "Din punct de vedere", "Najvažnija točka je". So in these tables the bare
/// full-stop word only fires when no lowercase word follows it: at the end of
/// the dictation, before a line break, before Parakeet's own punctuation or a
/// capitalised next sentence. One-directional, like every guard here: a missed
/// full stop is a word left as spoken.
///
/// Measured against synthesised speech through Parakeet Ultra and v3
/// (scratch/spoken-cues-check). The Danish, Norwegian and Catalan voices, and
/// v3 on Swedish and Slovenian, came back too garbled to test against, so
/// those tables rest on the sources alone. Parakeet sometimes splits a
/// compound ("kettős pont", "bodko čiarka", "vänster parentes"), so the
/// patterns allow the space, and misspells a few cues it otherwise gets
/// ("τελία", "дожка") — accepted where the misspelling isn't itself a word.
/// Words it glues together ("Ahojčárka") are out of reach. Romanian "linie
/// nouă" arrives as "linie 9" ("nouă" is also nine), which is a real line
/// reference, so it's left; "următorul rând" works.
///
/// NaturalLanguage can't identify Slovenian, so it's only chosen when it's the
/// user's one language or the mode's spoken language.
extension SpokenCues {
    /// A full-stop word that fires only when no lowercase word follows, with
    /// or without the recogniser's comma between ("važna točka, sutra
    /// nastavljamo" is a sentence that carries on, so "točka" is a word).
    private static func stop(_ word: String) -> String {
        "(?:\(word))(?![,;:]?[ \\t]+(?-i:\\p{Ll}))"
    }

    /// Lift `word` when one of `determiners` sits right before it ("het punt",
    /// "το κόμμα"), so the noun survives.
    private static func afterDeterminer(_ determiners: String, _ word: String) -> String {
        "\\b(?i:\(determiners))[ \\t]+(?i:\(word))\\b"
    }

    static let dutchTable = CueTable(
        cues: [
            .init(pattern: "nieuwe[ \\t]+alinea", output: "\n\n", role: .lineBreak),
            .init(pattern: "nieuwe[ \\t]+regel|regeleinde", output: "\n", role: .lineBreak),
            .init(pattern: "openingshaakje|linkerhaakje|haakje[ \\t]+openen", output: "(", role: .opener),
            .init(pattern: "sluitingshaakje|rechterhaakje|haakje[ \\t]+sluiten", output: ")", role: .closer),
            .init(pattern: "aanhalingsteken[ \\t]+openen|beginaanhalingsteken", output: "\u{201C}", role: .opener),
            .init(pattern: "aanhalingsteken[ \\t]+sluiten|eindaanhalingsteken", output: "\u{201D}", role: .closer),
            .init(pattern: "beletselteken", output: "\u{2026}", role: .mark),
            .init(pattern: "vraagteken", output: "?", role: .terminal),
            .init(pattern: "uitroep[ \\t]?teken", output: "!", role: .terminal),
            .init(pattern: "dubbele[ \\t]?punt", output: ":", role: .mark),
            .init(pattern: "punt[ \\t]?komma", output: ";", role: .mark),
            .init(pattern: "komma|comma", output: ",", role: .mark),   // Parakeet often writes the Dutch word the English way
            .init(pattern: "en-streepje", output: "\u{2013}", role: .spaced),
            .init(pattern: "afbreekstreepje", output: "-", role: .joiner),
            .init(pattern: stop("punt"), output: ".", role: .terminal, ambiguous: ["punt"]),
        ],
        protected: [afterDeterminer("het|een|de|dit|dat|elk|ieder|geen", "punt")]
    )

    static let swedishTable = CueTable(
        cues: [
            .init(pattern: "nytt[ \\t]+stycke", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:påbörja[ \\t]+)?ny[ \\t]+rad", output: "\n", role: .lineBreak),
            .init(pattern: "vänster,?[ \\t]?parentes|inledande[ \\t]+parentes", output: "(", role: .opener),
            .init(pattern: "höger,?[ \\t]?parentes|avslutande[ \\t]+parentes", output: ")", role: .closer),
            .init(pattern: "inledande[ \\t]+citattecken", output: "\u{201D}", role: .opener),
            .init(pattern: "avslutande[ \\t]+citattecken", output: "\u{201D}", role: .closer),
            .init(pattern: "ellips", output: "\u{2026}", role: .mark),
            .init(pattern: "frågetecken", output: "?", role: .terminal),
            .init(pattern: "utropstecken", output: "!", role: .terminal),
            .init(pattern: "kolon", output: ":", role: .mark),
            .init(pattern: "semikolon", output: ";", role: .mark),
            .init(pattern: "kommatecken|komma", output: ",", role: .mark),
            .init(pattern: "(?:kort[ \\t]+)?tankstreck", output: "\u{2013}", role: .spaced),
            .init(pattern: "bindestreck", output: "-", role: .joiner),
            .init(pattern: "snedstreck", output: "/", role: .joiner),
            .init(pattern: stop("punkt"), output: ".", role: .terminal, ambiguous: ["punkt"]),
        ],
        protected: [
            // "komma" is also the verb "come": after a modal or "att", and
            // before the particles of "komma ihåg", "komma överens"…
            "\\b(?i:att|ska|skall|kan|vill|måste|skulle|får|fick|kunde|borde|brukar|hinner|lyckas|tänker|behöver)[ \\t]+(?i:komma)\\b",
            "\\b(?i:komma)(?=[ \\t]+(?i:till|hem|in|ut|upp|ner|fram|tillbaka|överens|ihåg|åt|på|över|förbi|med|bort|igen|hit|dit|att|och|i)\\b)",
            // "punkt" is common gender, so only these precede it; "det" is also "it".
            afterDeterminer("en|varje|vilken|ingen|någon", "punkt"),
        ]
    )

    static let danishTable = CueTable(
        cues: [
            .init(pattern: "nyt[ \\t]+afsnit", output: "\n\n", role: .lineBreak),
            .init(pattern: "ny[ \\t]+linje|linjeskift", output: "\n", role: .lineBreak),
            .init(pattern: "startparentes|venstre[ \\t]+parentes|åben[ \\t]+parentes", output: "(", role: .opener),
            .init(pattern: "slutparentes|højre[ \\t]+parentes|lukket[ \\t]+parentes", output: ")", role: .closer),
            .init(pattern: "slutanførselstegn|(?:afsluttende|lukkende)[ \\t]+anførselstegn", output: "\u{201D}", role: .closer),
            .init(pattern: "(?:(?:startende|begyndende)[ \\t]+)?anførselstegn", output: "\u{201C}", role: .opener),
            .init(pattern: "ellipse", output: "\u{2026}", role: .mark),
            .init(pattern: "spørgsmålstegn", output: "?", role: .terminal),
            .init(pattern: "udråbstegn", output: "!", role: .terminal),
            .init(pattern: "kolon", output: ":", role: .mark),
            .init(pattern: "semikolon", output: ";", role: .mark),
            .init(pattern: "komma", output: ",", role: .mark),
            .init(pattern: "bindestreg", output: "-", role: .joiner),
            .init(pattern: "skråstreg", output: "/", role: .joiner),
            .init(pattern: stop("punktum"), output: ".", role: .terminal, ambiguous: ["punktum"]),
        ],
        protected: []
    )

    static let norwegianTable = CueTable(
        cues: [
            .init(pattern: "nytt[ \\t]+avsnitt", output: "\n\n", role: .lineBreak),
            .init(pattern: "ny[ \\t]+linje", output: "\n", role: .lineBreak),
            .init(pattern: "start[ \\t]?parentes|venstre[ \\t]?parentes", output: "(", role: .opener),
            .init(pattern: "slutt[ \\t]?parentes|høyre[ \\t]?parentes", output: ")", role: .closer),
            .init(pattern: "(?:venstre|begynnende)[ \\t]+anførselstegn", output: "\u{00AB}", role: .opener),
            .init(pattern: "(?:høyre|avsluttende)[ \\t]+anførselstegn", output: "\u{00BB}", role: .closer),
            .init(pattern: "ellipse", output: "\u{2026}", role: .mark),
            .init(pattern: "spørsmålstegn", output: "?", role: .terminal),
            .init(pattern: "utropstegn", output: "!", role: .terminal),
            .init(pattern: "kolon", output: ":", role: .mark),
            .init(pattern: "semikolon", output: ";", role: .mark),
            .init(pattern: "komma", output: ",", role: .mark),
            .init(pattern: "(?:kort[ \\t]+)?tankestrek", output: "\u{2013}", role: .spaced),
            .init(pattern: "bindestrek", output: "-", role: .joiner),
            .init(pattern: "skråstrek", output: "/", role: .joiner),
            .init(pattern: stop("punktum"), output: ".", role: .terminal, ambiguous: ["punktum"]),
        ],
        protected: []
    )

    static let finnishTable = CueTable(
        cues: [
            .init(pattern: "uusi[ \\t]+kappale", output: "\n\n", role: .lineBreak),
            .init(pattern: "uusi[ \\t]?rivi|rivinvaihto", output: "\n", role: .lineBreak),
            .init(pattern: "vasen[ \\t]+sulku(?:merkki)?", output: "(", role: .opener),
            .init(pattern: "oikea[ \\t]+(?:sulku(?:merkki)?|kaarisulje)", output: ")", role: .closer),
            .init(pattern: "vasen[ \\t]+lainausmerkki", output: "\u{201D}", role: .opener),
            .init(pattern: "oikea[ \\t]+lainausmerkki", output: "\u{201D}", role: .closer),
            .init(pattern: "ellipsi", output: "\u{2026}", role: .mark),
            .init(pattern: "kysymysmerkki", output: "?", role: .terminal),
            .init(pattern: "huutomerkki", output: "!", role: .terminal),
            .init(pattern: "kaksoispiste", output: ":", role: .mark),
            .init(pattern: "puolipiste", output: ";", role: .mark),
            .init(pattern: "pilkku", output: ",", role: .mark),
            .init(pattern: "yhdysmerkki", output: "-", role: .joiner),
            .init(pattern: "kauttaviiva|vinoviiva", output: "/", role: .joiner),
            .init(pattern: stop("piste"), output: ".", role: .terminal, ambiguous: ["piste"]),
        ],
        protected: []
    )

    static let polishTable = CueTable(
        cues: [
            .init(pattern: "nowy[ \\t]+akapit", output: "\n\n", role: .lineBreak),
            .init(pattern: "nowa[ \\t]+linia|nowy[ \\t]+wiersz|od[ \\t]+nowej[ \\t]+linii", output: "\n", role: .lineBreak),
            .init(pattern: "otwórz[ \\t]+nawias|otwieram[ \\t]+nawias|nawias[ \\t]+otwarty", output: "(", role: .opener),
            .init(pattern: "zamknij[ \\t]+nawias|zamykam[ \\t]+nawias|nawias[ \\t]+zamknięty", output: ")", role: .closer),
            .init(pattern: "otwórz[ \\t]+cudzysłów|otwieram[ \\t]+cudzysłów", output: "\u{201E}", role: .opener),
            .init(pattern: "zamknij[ \\t]+cudzysłów|zamykam[ \\t]+cudzysłów|koniec[ \\t]+cytatu", output: "\u{201D}", role: .closer),
            .init(pattern: "wielokropek", output: "\u{2026}", role: .mark),
            .init(pattern: "znak[ \\t]+zapytania|pytajnik", output: "?", role: .terminal),
            .init(pattern: "wykrzyknik", output: "!", role: .terminal),
            .init(pattern: "dwukropek", output: ":", role: .mark),
            .init(pattern: "średnik", output: ";", role: .mark),
            .init(pattern: "przecinek", output: ",", role: .mark),
            .init(pattern: "myślnik", output: "\u{2013}", role: .spaced),
            .init(pattern: "ukośnik", output: "/", role: .joiner),
            .init(pattern: stop("kropka"), output: ".", role: .terminal, ambiguous: ["kropka"]),
        ],
        protected: []
    )

    static let czechTable = CueTable(
        cues: [
            .init(pattern: "nový[ \\t]+odstavec", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:nový|další)[ \\t]+řádek", output: "\n", role: .lineBreak),
            .init(pattern: "levá[ \\t]+závorka", output: "(", role: .opener),
            .init(pattern: "pravá[ \\t]+závorka|konec[ \\t]+závorky", output: ")", role: .closer),
            .init(pattern: "uvozovky[ \\t]+dole", output: "\u{201E}", role: .opener),
            .init(pattern: "uvozovky[ \\t]+nahoře", output: "\u{201C}", role: .closer),
            .init(pattern: "trojtečka|tři[ \\t]+tečky", output: "\u{2026}", role: .mark),
            .init(pattern: "otazník", output: "?", role: .terminal),
            .init(pattern: "vykřičník", output: "!", role: .terminal),
            .init(pattern: "dvojtečka", output: ":", role: .mark),
            .init(pattern: "středník", output: ";", role: .mark),
            .init(pattern: "čárka", output: ",", role: .mark),
            .init(pattern: "pomlčka[ \\t]+ve[ \\t]+slově|spojovník", output: "-", role: .joiner),
            .init(pattern: "pomlčka", output: "\u{2013}", role: .spaced),
            .init(pattern: "lomítko", output: "/", role: .joiner),
            .init(pattern: stop("tečka"), output: ".", role: .terminal, ambiguous: ["tečka"]),
        ],
        protected: []
    )

    static let slovakTable = CueTable(
        cues: [
            .init(pattern: "nový[ \\t]+odsek", output: "\n\n", role: .lineBreak),
            .init(pattern: "nový[ \\t]+riadok", output: "\n", role: .lineBreak),
            .init(pattern: "ľavá[ \\t]+zátvorka", output: "(", role: .opener),
            .init(pattern: "pravá[ \\t]+zátvorka", output: ")", role: .closer),
            .init(pattern: "koniec[ \\t]+úvodzoviek", output: "\u{201C}", role: .closer),
            .init(pattern: "úvodzovka|úvodzovky", output: "\u{201E}", role: .opener),
            .init(pattern: "trojbodka", output: "\u{2026}", role: .mark),
            .init(pattern: "otáznik", output: "?", role: .terminal),
            .init(pattern: "výkričník", output: "!", role: .terminal),
            .init(pattern: "dvojbodka", output: ":", role: .mark),
            .init(pattern: "bodko[ \\t]?čiarka", output: ";", role: .mark),
            .init(pattern: "čiarka", output: ",", role: .mark),
            .init(pattern: "pomlčka", output: "\u{2013}", role: .spaced),
            .init(pattern: "spojovník", output: "-", role: .joiner),
            .init(pattern: "lomka", output: "/", role: .joiner),
            .init(pattern: stop("bodka"), output: ".", role: .terminal, ambiguous: ["bodka"]),
        ],
        protected: []
    )

    static let slovenianTable = CueTable(
        cues: [
            .init(pattern: "nov[ \\t]+odstavek", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:nova|naslednja)[ \\t]+vrstica", output: "\n", role: .lineBreak),
            .init(pattern: "odprti[ \\t]+oklepaj", output: "(", role: .opener),
            .init(pattern: "zaprti[ \\t]+oklepaj", output: ")", role: .closer),
            .init(pattern: "končni[ \\t]+narekovaj", output: "\u{00AB}", role: .closer),
            .init(pattern: "narekovaj", output: "\u{00BB}", role: .opener),
            .init(pattern: "tri[ \\t]+pike", output: "\u{2026}", role: .mark),
            .init(pattern: stop("vprašaj"), output: "?", role: .terminal, ambiguous: ["vprašaj"]),   // also "ask!"
            .init(pattern: "klicaj", output: "!", role: .terminal),
            .init(pattern: "dvopičje", output: ":", role: .mark),
            .init(pattern: "podpičje", output: ";", role: .mark),
            .init(pattern: "vejica", output: ",", role: .mark),
            .init(pattern: "pomišljaj", output: "\u{2013}", role: .spaced),
            .init(pattern: "vezaj", output: "-", role: .joiner),
            .init(pattern: "poševnica(?:[ \\t]+naprej)?", output: "/", role: .joiner),
            .init(pattern: stop("pika"), output: ".", role: .terminal, ambiguous: ["pika"]),
        ],
        protected: []
    )

    static let croatianTable = CueTable(
        cues: [
            .init(pattern: "novi[ \\t]+(?:odlomak|paragraf|ulomak)", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:novi|sljedeći)[ \\t]+red(?:ak)?", output: "\n", role: .lineBreak),
            .init(pattern: "otvorena[ \\t]+zagrada", output: "(", role: .opener),
            .init(pattern: "zatvorena[ \\t]+zagrada", output: ")", role: .closer),
            .init(pattern: "trotočje", output: "\u{2026}", role: .mark),
            .init(pattern: stop("upitnik"), output: "?", role: .terminal, ambiguous: ["upitnik"]),   // also "questionnaire"
            .init(pattern: "uskličnik", output: "!", role: .terminal),
            .init(pattern: "dvotočka", output: ":", role: .mark),
            .init(pattern: "točka[ \\t]?-?[ \\t]?zarez", output: ";", role: .mark),
            .init(pattern: "zarez", output: ",", role: .mark),
            .init(pattern: "crtica", output: "\u{2013}", role: .spaced),
            .init(pattern: "spojnica", output: "-", role: .joiner),
            .init(pattern: "kosa[ \\t]+crta", output: "/", role: .joiner),
            .init(pattern: stop("točka"), output: ".", role: .terminal, ambiguous: ["točka"]),
        ],
        protected: []
    )

    static let romanianTable = CueTable(
        cues: [
            .init(pattern: "paragraf[ \\t]+nou", output: "\n\n", role: .lineBreak),
            .init(pattern: "linie[ \\t]+nouă|următorul[ \\t]+rând", output: "\n", role: .lineBreak),
            .init(pattern: "parantez[ăa][ \\t]+(?:rotund[ăa],?[ \\t]+)?deschis[ăa]", output: "(", role: .opener),
            .init(pattern: "parantez[ăa][ \\t]+(?:rotund[ăa],?[ \\t]+)?închis[ăa]", output: ")", role: .closer),
            .init(pattern: "ghilimele[ \\t]+închise", output: "\u{201D}", role: .closer),
            .init(pattern: "ghilimele(?:[ \\t]+deschise)?", output: "\u{201E}", role: .opener),
            .init(pattern: "puncte[ \\t]+de[ \\t]+suspensie", output: "\u{2026}", role: .mark),
            .init(pattern: "semnul[ \\t]+întrebării|semn[ \\t]+de[ \\t]+întrebare", output: "?", role: .terminal),
            .init(pattern: "semnul[ \\t]+exclamării|semn[ \\t]+de[ \\t]+exclamare", output: "!", role: .terminal),
            .init(pattern: "două[ \\t]+puncte", output: ":", role: .mark),
            .init(pattern: "punct[ \\t]+și[ \\t]+virgul[ăa]", output: ";", role: .mark),
            .init(pattern: "virgulă", output: ",", role: .mark),
            .init(pattern: "cratimă", output: "-", role: .joiner),
            .init(pattern: "bară[ \\t]+oblică", output: "/", role: .joiner),
            .init(pattern: stop("punct"), output: ".", role: .terminal, ambiguous: ["punct"]),
        ],
        protected: [afterDeterminer("un|acest|acel|fiecare|niciun|alt", "punct")]
    )

    static let hungarianTable = CueTable(
        cues: [
            .init(pattern: "új[ \\t]+bekezdés", output: "\n\n", role: .lineBreak),
            .init(pattern: "új[ \\t]+sor|sortörés|következő[ \\t]+sor", output: "\n", role: .lineBreak),
            .init(pattern: "bal[ \\t]+zárójel|nyitó[ \\t]+zárójel|zárójel[ \\t]+nyitva", output: "(", role: .opener),
            .init(pattern: "jobb[ \\t]+zárójel|csukó[ \\t]+zárójel|berekesztő[ \\t]+zárójel|zárójel[ \\t]+zárva", output: ")", role: .closer),
            .init(pattern: "idézet[ \\t]+kezdete|idézőjel[ \\t]+nyitva|kezdő[ \\t]+macskaköröm", output: "\u{201E}", role: .opener),
            .init(pattern: "idézet[ \\t]+vége|idézőjel[ \\t]+(?:be)?zárva|záró[ \\t]+macskaköröm", output: "\u{201D}", role: .closer),
            .init(pattern: "hármaspont|pont[ \\t]+pont[ \\t]+pont", output: "\u{2026}", role: .mark),
            .init(pattern: "kérdőjel", output: "?", role: .terminal),
            .init(pattern: "felkiáll?tójel", output: "!", role: .terminal),
            .init(pattern: "kettős[ \\t]?pont", output: ":", role: .mark),
            .init(pattern: "pontos[ \\t]?vess?ző", output: ";", role: .mark),
            .init(pattern: "vess?ző", output: ",", role: .mark),
            .init(pattern: "gondolatjel|nagykötőjel", output: "\u{2013}", role: .spaced),
            .init(pattern: "kötőjel", output: "-", role: .joiner),
            // "pont" is also "exactly" ("pont most"), hence `stop`.
            .init(pattern: stop("pont"), output: ".", role: .terminal, ambiguous: ["pont"]),
        ],
        protected: [afterDeterminer("a|az|egy|ez|minden|melyik", "pont")]
    )

    static let bulgarianTable = CueTable(
        cues: [
            .init(pattern: "(?:започване[ \\t]+на[ \\t]+)?нов[ \\t]+параграф", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:на[ \\t]+)?нов[ \\t]?ред", output: "\n", role: .lineBreak),
            .init(pattern: "въпросителен[ \\t]+знак|въпросителна", output: "?", role: .terminal),
            .init(pattern: "удивителен[ \\t]+знак|удивителна|възклицателен[ \\t]+знак|възклицателна", output: "!", role: .terminal),
            .init(pattern: "за[ \\t]?петая|запетайка", output: ",", role: .mark),
            .init(pattern: stop("точка"), output: ".", role: .terminal, ambiguous: ["точка"]),
        ],
        protected: []
    )

    static let greekTable = CueTable(
        cues: [
            .init(pattern: "νέα[ \\t]+παράγραφο[ςσ]?", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:νέα|επόμενη)[ \\t]+(?:γραμμή|σειρά)", output: "\n", role: .lineBreak),
            .init(pattern: "άνοιγμα[ \\t]+παρένθεση[ςσ]?", output: "(", role: .opener),
            .init(pattern: "κλείσιμο[ \\t]+παρένθεση[ςσ]?", output: ")", role: .closer),
            .init(pattern: "εισαγωγικό[ \\t]+κλεισίματος", output: "\u{00BB}", role: .closer),
            .init(pattern: "εισαγωγικό(?:[ \\t]+ανοίγματος)?", output: "\u{00AB}", role: .opener),
            .init(pattern: "αποσιωπητικά", output: "\u{2026}", role: .mark),
            // Greek's question mark is the semicolon glyph; the Latin one has
            // to be asked for by name.
            .init(pattern: "λατινικό[ \\t]+ερωτηματικό", output: "?", role: .terminal),
            .init(pattern: "ελληνικό[ \\t]+ερωτηματικό", output: ";", role: .terminal),
            .init(pattern: stop("ερωτηματικό"), output: ";", role: .terminal, ambiguous: ["ερωτηματικό"]),   // also "interrogative"
            .init(pattern: "θαυμαστικό", output: "!", role: .terminal),
            .init(pattern: "άνω[ \\t]+και[ \\t]+κάτω[ \\t]+τελε?ία", output: ":", role: .mark),
            .init(pattern: "κόμμα", output: ",", role: .mark),
            .init(pattern: "παύλα", output: "\u{2013}", role: .spaced),
            .init(pattern: "ενωτικό", output: "-", role: .joiner),
            .init(pattern: stop("τελε?ία"), output: ".", role: .terminal, ambiguous: ["τελεία"]),
        ],
        // "κόμμα" is also a political party.
        protected: [afterDeterminer("το|ένα|του|στο|κάθε|ποιο", "κόμμα")]
    )

    static let russianTable = CueTable(
        cues: [
            .init(pattern: "новый[ \\t]+абзац", output: "\n\n", role: .lineBreak),
            .init(pattern: "новая[ \\t]+строка|с[ \\t]+новой[ \\t]+строк[иы]|с[ \\t]+новой[ \\t]+строчки", output: "\n", role: .lineBreak),
            .init(pattern: "открывающая[ \\t]+(?:круглая[ \\t]+)?скобка|скобк[аи][ \\t]+открывается|скобки[ \\t]+открываются|открыть[ \\t]+скобку", output: "(", role: .opener),
            .init(pattern: "закрывающая[ \\t]+(?:круглая[ \\t]+)?скобка|скобк[аи][ \\t]+закрывается|скобки[ \\t]+закрываются|закрыть[ \\t]+скобку", output: ")", role: .closer),
            .init(pattern: "открыть[ \\t]+кавычки|открывающая[ \\t]+кавычка|кавычки[ \\t]+открываются", output: "\u{00AB}", role: .opener),
            .init(pattern: "закрыть[ \\t]+кавычки|закрывающая[ \\t]+кавычка|кавычки[ \\t]+закрываются", output: "\u{00BB}", role: .closer),
            .init(pattern: "многоточие", output: "\u{2026}", role: .mark),
            .init(pattern: "вопросительный[ \\t]+знак|знак[ \\t]+вопроса", output: "?", role: .terminal),
            .init(pattern: "восклицательный[ \\t]+знак", output: "!", role: .terminal),
            .init(pattern: "двоеточие", output: ":", role: .mark),
            .init(pattern: "точка[ \\t]+с[ \\t]+запятой", output: ";", role: .mark),
            .init(pattern: "запятая", output: ",", role: .mark),
            .init(pattern: "тире", output: "\u{2014}", role: .spaced),
            .init(pattern: "дефис", output: "-", role: .joiner),
            .init(pattern: "косая[ \\t]+черта", output: "/", role: .joiner),
            .init(pattern: "конец[ \\t]+предложения", output: ".", role: .terminal),
            .init(pattern: stop("точка"), output: ".", role: .terminal, ambiguous: ["точка"]),
        ],
        protected: []
    )

    static let ukrainianTable = CueTable(
        cues: [
            .init(pattern: "новий[ \\t]+абзац", output: "\n\n", role: .lineBreak),
            .init(pattern: "новий[ \\t]+рядок", output: "\n", role: .lineBreak),
            .init(pattern: "відкрита[ \\t]+(?:кругла[ \\t]+)?д[уо]жка", output: "(", role: .opener),
            .init(pattern: "закрита[ \\t]+(?:кругла[ \\t]+)?д[уо]жка", output: ")", role: .closer),
            .init(pattern: "трикрапка", output: "\u{2026}", role: .mark),
            .init(pattern: "знак[ \\t]+питання", output: "?", role: .terminal),
            .init(pattern: "знак[ \\t]?о[ \\t]?клику", output: "!", role: .terminal),
            .init(pattern: "двокрапка", output: ":", role: .mark),
            .init(pattern: "крапка[ \\t]+з[ \\t]+комою", output: ";", role: .mark),
            .init(pattern: "кома", output: ",", role: .mark),
            .init(pattern: "тире", output: "\u{2014}", role: .spaced),
            .init(pattern: "дефіс", output: "-", role: .joiner),
            .init(pattern: "скісна[ \\t]+риска", output: "/", role: .joiner),
            .init(pattern: stop("крапка|точка"), output: ".", role: .terminal, ambiguous: ["крапка", "точка"]),
        ],
        protected: []
    )

    static let catalanTable = CueTable(
        cues: [
            .init(pattern: "punt[ \\t]+i[ \\t]+a[ \\t]+part", output: ".\n\n", role: .lineBreak),
            .init(pattern: "paràgraf[ \\t]+nou", output: "\n\n", role: .lineBreak),
            .init(pattern: "nova[ \\t]+línia", output: "\n", role: .lineBreak),
            .init(pattern: "parèntesi[ \\t]+d['’]obertura", output: "(", role: .opener),
            .init(pattern: "parèntesi[ \\t]+de[ \\t]+tancament", output: ")", role: .closer),
            .init(pattern: "cometes[ \\t]+d['’]obertura", output: "\u{201C}", role: .opener),
            .init(pattern: "cometes[ \\t]+de[ \\t]+tancament", output: "\u{201D}", role: .closer),
            .init(pattern: "punts[ \\t]+suspensius", output: "\u{2026}", role: .mark),
            .init(pattern: "interrogant", output: "?", role: .terminal),
            .init(pattern: "signe[ \\t]+d['’]exclamació", output: "!", role: .terminal),
            .init(pattern: "dos[ \\t]+punts", output: ":", role: .mark),
            .init(pattern: "punt[ \\t]+i[ \\t]+coma", output: ";", role: .mark),
            .init(pattern: "coma", output: ",", role: .mark),
            .init(pattern: "guionet", output: "-", role: .joiner),
            .init(pattern: "barra[ \\t]+inclinada(?:[ \\t]+cap[ \\t]+endavant)?", output: "/", role: .joiner),
            .init(pattern: "punt[ \\t]+i[ \\t]+seguit|punt[ \\t]+final", output: ".", role: .terminal),
            .init(pattern: stop("punt"), output: ".", role: .terminal, ambiguous: ["punt"]),
        ],
        protected: [
            afterDeterminer("el|un|al|del|aquest|aquell|cada|cap|quin", "punt"),
            afterDeterminer("una|la|en|aquesta|cada|quina", "coma"),
            afterDeterminer("un|el|aquest|cada", "interrogant"),
        ]
    )
}
