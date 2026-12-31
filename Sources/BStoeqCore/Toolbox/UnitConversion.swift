import Foundation

public struct MeasureUnit: Equatable, Sendable {
    public enum Quantity: String, Sendable {
        case length, mass, temperature, volume, area, speed, time, data, pressure, energy, power, angle, torque, force, frequency, fuel, currency
    }
    public let symbol: String
    public let quantity: Quantity
    /// base = value * factor + offset. For fuel the factor is a kind, see `UnitConverter.convert`.
    let factor: Double
    let offset: Double
    let names: [String]
    init(_ symbol: String, _ quantity: Quantity, _ factor: Double, offset: Double = 0, _ names: String...) {
        self.symbol = symbol; self.quantity = quantity; self.factor = factor; self.offset = offset; self.names = names
    }
}

/// Euro reference rates of the European Central Bank: how much of a currency one euro buys.
public struct ExchangeRates: Codable, Equatable, Sendable {
    public var day: String
    public var perEuro: [String: Double]
    public init(day: String, perEuro: [String: Double]) { self.day = day; self.perEuro = perEuro }
    public static let source = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    public init?(xml: Data) {
        final class Reader: NSObject, XMLParserDelegate {
            var day = "", rates: [String: Double] = [:]
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
                if let time = attributes["time"] { day = time }
                if let code = attributes["currency"], code.count == 3, let rate = attributes["rate"].flatMap(Double.init), rate.isFinite, rate > 0 { rates[code] = rate }
            }
        }
        let reader = Reader(), parser = XMLParser(data: xml)
        parser.delegate = reader; parser.shouldResolveExternalEntities = false
        guard parser.parse(), !reader.day.isEmpty, !reader.rates.isEmpty else { return nil }
        day = reader.day; perEuro = reader.rates; perEuro["EUR"] = 1
    }
}

public enum UnitConverter {
    public struct Query: Equatable, Sendable {
        public var value: Double
        public var from: MeasureUnit
        public var to: MeasureUnit?
    }
    public struct Result: Equatable, Sendable { public var value: Double; public var unit: MeasureUnit }

    static let units: [MeasureUnit] = [
        .init("m", .length, 1, "metre", "meter", "meters", "metres"), .init("km", .length, 1000, "kilometre", "kilometer", "kilometers"),
        .init("cm", .length, 0.01, "santimetre", "santim", "centimeter", "centimetre", "zentimeter"), .init("mm", .length, 0.001, "milimetre", "millimeter", "millimetre"),
        .init("µm", .length, 1e-6, "um", "mikron", "micron", "mikrometre", "micrometer", "micrometre", "mikrometer"), .init("nm", .length, 1e-9, "nanometre", "nanometer"),
        .init("in", .length, 0.0254, "inç", "inch", "inches", "zoll", "\""), .init("ft", .length, 0.3048, "fit", "foot", "feet", "fuß", "fuss", "'"),
        .init("yd", .length, 0.9144, "yarda", "yard", "yards"), .init("mi", .length, 1609.344, "mil", "mile", "miles", "meile", "meilen"),
        .init("nmi", .length, 1852, "deniz mili", "nautical mile", "seemeile", "nautische meile"),
        .init("kg", .mass, 1, "kilo", "kilogram", "kilogramm", "kilograms"), .init("g", .mass, 0.001, "gr", "gram", "gramm", "grams"),
        .init("mg", .mass, 1e-6, "miligram", "milligram", "milligramm"), .init("t", .mass, 1000, "ton", "tons", "tonne", "tonnes"),
        .init("lb", .mass, 0.45359237, "lbs", "libre", "pound", "pounds", "pfund"), .init("oz", .mass, 0.028349523125, "ons", "ounce", "ounces", "unze"),
        .init("st", .mass, 6.35029318, "stone"),
        .init("°C", .temperature, 1, offset: 273.15, "c", "celsius", "santigrat", "derece", "santigrat derece"),
        .init("°F", .temperature, 5.0 / 9, offset: 273.15 - 32 * 5.0 / 9, "f", "fahrenheit", "fahrenhayt"), .init("K", .temperature, 1, "kelvin"),
        .init("L", .volume, 1, "l", "lt", "litre", "liter", "liters"), .init("mL", .volume, 0.001, "ml", "mililitre", "milliliter", "millilitre", "cc"),
        .init("cL", .volume, 0.01, "cl", "santilitre", "centiliter", "centilitre", "zentiliter"), .init("m³", .volume, 1000, "m3", "metreküp", "cubic meter", "cubic metre", "kubikmeter"),
        .init("gal", .volume, 3.785411784, "galon", "gallon", "gallons", "gallone"), .init("gal (UK)", .volume, 4.54609, "imperial gallon", "uk gallon", "ukgal"),
        .init("pt", .volume, 0.473176473, "pint", "pints"), .init("cup", .volume, 0.2365882365, "cups", "su bardağı", "bardak", "tasse"),
        .init("fl oz", .volume, 0.0295735295625, "floz", "fluid ounce", "flüssigunze"), .init("tbsp", .volume, 0.01478676478125, "yemek kaşığı", "tablespoon", "esslöffel"),
        .init("tsp", .volume, 0.00492892159375, "çay kaşığı", "teaspoon", "teelöffel"),
        .init("m²", .area, 1, "m2", "sqm", "sq m", "metrekare", "square meter", "square metre", "quadratmeter"), .init("km²", .area, 1e6, "km2", "sq km", "kilometrekare", "square kilometer", "square kilometre", "quadratkilometer"),
        .init("cm²", .area, 1e-4, "cm2", "santimetrekare", "square centimeter", "square centimetre", "quadratzentimeter"), .init("ha", .area, 1e4, "hektar", "hectare"),
        .init("dönüm", .area, 1000, "donum", "dekar"), .init("ac", .area, 4046.8564224, "acre", "acres", "akre"), .init("ft²", .area, 0.09290304, "ft2", "sqft", "sq ft", "square foot", "square feet", "quadratfuß"),
        .init("mi²", .area, 2_589_988.110336, "mi2", "sq mi", "mil kare", "milkare", "square mile", "square miles", "quadratmeile"),
        .init("m/s", .speed, 1, "ms⁻¹", "metre/saniye", "meters per second", "metres per second", "meter pro sekunde"),
        .init("km/h", .speed, 1 / 3.6, "kmh", "km/sa", "kph", "kmsa", "kilometre/saat", "kilometers per hour", "kilometres per hour", "kilometer pro stunde", "stundenkilometer"),
        .init("km/s", .speed, 1000), .init("mph", .speed, 0.44704, "mi/h", "mil/saat", "miles per hour", "meilen pro stunde"), .init("kn", .speed, 1852.0 / 3600, "knot", "knots", "knoten", "deniz mili/saat"),
        .init("s", .time, 1, "sn", "saniye", "sec", "secs", "second", "seconds", "sekunde", "sekunden"), .init("ms", .time, 0.001, "milisaniye", "millisecond", "millisekunde"),
        .init("min", .time, 60, "dk", "dakika", "mins", "minute", "minutes", "minuten"), .init("h", .time, 3600, "sa", "saat", "hr", "hrs", "hour", "hours", "stunde", "stunden"),
        .init("d", .time, 86400, "gün", "gun", "day", "days", "tag", "tage"), .init("wk", .time, 604800, "hafta", "week", "weeks", "woche", "wochen"),
        .init("yr", .time, 31557600, "yıl", "yil", "year", "years", "jahr", "jahre"),
        .init("B", .data, 1, "bayt", "byte", "bytes"), .init("KB", .data, 1e3, "kb", "kilobayt", "kilobyte"), .init("MB", .data, 1e6, "mb", "megabayt", "megabyte"),
        .init("GB", .data, 1e9, "gb", "gigabayt", "gigabyte"), .init("TB", .data, 1e12, "tb", "terabayt", "terabyte"),
        .init("KiB", .data, 1024, "kib"), .init("MiB", .data, 1_048_576, "mib"), .init("GiB", .data, 1_073_741_824, "gib"), .init("TiB", .data, 1_099_511_627_776, "tib"),
        .init("bit", .data, 0.125, "bits"), .init("kbit", .data, 125, "Kb", "kilobit"), .init("Mbit", .data, 125_000, "Mb", "mbit", "megabit"), .init("Gbit", .data, 125_000_000, "Gb", "gbit", "gigabit"),
        .init("Tbit", .data, 125_000_000_000, "Tb", "tbit", "terabit"),
        .init("Pa", .pressure, 1, "pa", "paskal", "pascal"), .init("mPa", .pressure, 0.001, "milipaskal", "millipascal"), .init("kPa", .pressure, 1000, "kpa", "kilopaskal", "kilopascal"),
        .init("MPa", .pressure, 1e6, "mpa", "megapaskal", "megapascal"), .init("bar", .pressure, 1e5, "bars"), .init("mbar", .pressure, 100, "hpa", "milibar", "millibar", "hectopascal", "hektopascal"),
        .init("atm", .pressure, 101325, "atmosfer", "atmosphere", "atmosphäre"), .init("psi", .pressure, 6894.757293168), .init("mmHg", .pressure, 133.322387415, "mmhg", "torr"),
        .init("J", .energy, 1, "j", "jul", "joule"), .init("kJ", .energy, 1000, "kj", "kilojul", "kilojoule"), .init("cal", .energy, 4.184, "kalori", "calorie", "kalorie"),
        .init("kcal", .energy, 4184, "kilokalori", "kilocalorie", "kilokalorie"), .init("Wh", .energy, 3600, "wh", "watt hour", "wattstunde"),
        .init("kWh", .energy, 3.6e6, "kwh", "kilovatsaat", "kilovat saat", "kilowatt hour", "kilowattstunde"), .init("BTU", .energy, 1055.05585262, "btu"),
        .init("W", .power, 1, "w", "vat", "watt"), .init("mW", .power, 0.001, "milivat", "milliwatt"), .init("kW", .power, 1000, "kw", "kilovat", "kilowatt"), .init("MW", .power, 1e6, "megavat", "megawatt"),
        .init("hp", .power, 745.69987158227, "horsepower"), .init("PS", .power, 735.49875, "ps", "bg", "beygir", "beygir gücü", "pferdestärke"),
        .init("°", .angle, .pi / 180, "deg", "degree", "grad", "derece"), .init("rad", .angle, 1, "radyan", "radian", "radiant"),
        // "Nm" is the way newton metres are written; "nm" alone is a nanometre.
        .init("N·m", .torque, 1, "Nm", "nm", "n·m", "n*m", "n.m", "newton metre", "newton meter", "newtonmeter"),
        .init("lb·ft", .torque, 1.3558179483314, "lbft", "lb-ft", "ft-lb", "ftlb", "foot-pound", "foot pound"),
        .init("N", .force, 1, "newton"), .init("kN", .force, 1000, "kilonewton"), .init("kgf", .force, 9.80665, "kp"), .init("lbf", .force, 4.4482216152605),
        .init("Hz", .frequency, 1, "hz", "hertz"), .init("kHz", .frequency, 1e3, "khz", "kilohertz"), .init("MHz", .frequency, 1e6, "mhz", "megahertz"), .init("GHz", .frequency, 1e9, "ghz", "gigahertz"),
        .init("rpm", .frequency, 1.0 / 60, "d/dk", "devir", "u/min", "revolutions per minute", "umdrehungen pro minute"),
        // Litres per 100 km fall while miles per gallon rise, so the base is km per litre and one of them is inverted.
        .init("L/100 km", .fuel, -100, "l/100km", "l/100", "lt/100km", "liters per 100 km", "litres per 100 km", "liter pro 100 km"),
        .init("km/L", .fuel, 1, "km/l", "km/lt", "kilometers per liter", "kilometres per litre"), .init("mpg", .fuel, 0.425143707430272, "miles per gallon")
    ]

    /// The pound and the "Pfund" are weights as well.
    private static let currencyNames: [String: String] = [
        "₺": "TRY", "tl": "TRY", "lira": "TRY", "türk lirası": "TRY", "$": "USD", "dolar": "USD", "dollar": "USD", "us dollar": "USD", "us-dollar": "USD",
        "€": "EUR", "euro": "EUR", "avro": "EUR", "£": "GBP", "sterlin": "GBP", "sterling": "GBP", "pound": "GBP", "british pound": "GBP", "pfund": "GBP", "¥": "JPY", "yen": "JPY",
        "frank": "CHF", "franc": "CHF", "swiss franc": "CHF", "franken": "CHF", "schweizer franken": "CHF", "yuan": "CNY"
    ]
    static func unit(_ name: String, rates: ExchangeRates? = nil) -> MeasureUnit? { meanings(name, rates: rates).first }
    /// Everything a name can mean, the likeliest first. "ms" and "MS" mean the same to a person in a hurry, "mW" and "MW" do not: exact spelling first, then any case.
    static func meanings(_ name: String, rates: ExchangeRates? = nil) -> [MeasureUnit] {
        let name = name.trimmingCharacters(in: .whitespaces), lower = name.lowercased(with: Locale(identifier: "en"))
        guard !name.isEmpty else { return [] }
        var spellings = [lower, name.lowercased(with: Locale(identifier: "tr"))]
        // "centimeters", "Metern" and "Unzen" are names with an ending.
        if lower.count > 4, lower.hasSuffix("s") || lower.hasSuffix("n") { spellings.append(String(lower.dropLast())) }
        var found = units.filter { $0.symbol == name } + units.filter { $0.names.contains(name) }
        found += units.filter { unit in spellings.contains(where: unit.names.contains) } + units.filter { $0.symbol.lowercased() == lower }
        // "degrees Fahrenheit", "Grad Celsius", "derece fahrenheit" and "° C"; without a scale it can be Celsius.
        if let degree = ["degrees", "degree", "derece", "deg", "grad", "°"].first(where: { (lower + " ").hasPrefix($0 + " ") }) {
            let scale = String(lower.dropFirst(degree.count))
            found += meanings(scale.isEmpty ? "c" : scale).filter { $0.quantity == .temperature }
        }
        let code = spellings.lazy.compactMap { currencyNames[$0] }.first ?? name.uppercased(with: Locale(identifier: "en"))
        // Named even before the rates are here, so that the page can say it needs them.
        if let rate = rates?.perEuro[code] { found.append(MeasureUnit(code, .currency, 1 / rate)) }
        else if rates == nil, currencyCodes.contains(code) { found.append(MeasureUnit(code, .currency, .nan)) }
        return found
    }
    static let currencyCodes: Set<String> = ["TRY", "USD", "EUR", "GBP", "JPY", "CHF", "CNY", "AUD", "CAD", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF",
                                             "RON", "ISK", "BRL", "HKD", "IDR", "ILS", "INR", "KRW", "MXN", "MYR", "NZD", "PHP", "SGD", "THB", "ZAR"]

    /// "5 km", "5km mi", "12,5 inç cm", "100 usd → try", "3 ft to m", "20 kg kaç lb".
    public static func parse(_ text: String, rates: ExchangeRates? = nil, locale: Locale) -> Query? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")
        // A currency sign may stand in front: "$100 try".
        if let first = text.first, "$€£¥₺".contains(first) {
            let rest = text.dropFirst().drop { $0 == " " }
            let digits = rest.prefix { $0.isNumber || ".,".contains($0) }
            text = digits + " " + String(first) + " " + rest.dropFirst(digits.count)
        }
        let digits = text.prefix { $0.isASCII && $0.isNumber || ".,-+".contains($0) }
        guard let value = number(String(digits), locale: locale) else { return nil }
        let rest = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces), words = rest.split(separator: " ")
        // Names have few words; trying every one of a long text that was pasted would take seconds.
        guard words.count <= 10 else { return nil }
        if let whole = unit(rest, rates: rates) { return Query(value: value, from: whole, to: nil) }
        var halves = ["→", "->", "=", " kaç ", " to ", " in ", " nach ", " als ", " as "].compactMap { separator in
            rest.range(of: separator, options: .caseInsensitive).map { (String(rest[..<$0.lowerBound]), String(rest[$0.upperBound...])) }
        }
        // Names may hold spaces ("fl oz"), so every split is tried.
        halves += words.indices.dropFirst().map { (words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")) }
        for (from, to) in halves {
            let targets = meanings(to, rates: rates)
            // "100 pound euro" is about money, "100 pound kg" about weight.
            for unit in targets.isEmpty ? [] : meanings(from, rates: rates) {
                if let target = targets.first(where: { $0.quantity == unit.quantity }) { return Query(value: value, from: unit, to: target) }
            }
        }
        return nil
    }

    /// "1.234,5", "1,234.5", "12,5" and "12.5". A single mark is the decimal one, unless the language groups its thousands like that: a
    /// Turkish page writes 25000 as "25.000", and typing that must not mean 25. Other groups are typing errors, but for the Indian "1,00,000".
    static func number(_ text: String, locale: Locale) -> Double? {
        let marks = text.filter { ".,".contains($0) }
        let thousands = marks == locale.groupingSeparator && text.wholeMatch(of: #/[+-]?[1-9]\d{0,2}[.,]\d{3}/#) != nil
        let decimal = Set(marks).count == 2 ? marks.last : marks.count == 1 && !thousands ? marks.first : nil
        let parts = decimal.map { text.split(separator: $0, omittingEmptySubsequences: false) } ?? [text[...]]
        guard parts.count < 3, parts[0].wholeMatch(of: #/[+-]?(\d*|\d{1,3}([.,]\d{2,3})*[.,]\d{3})/#) != nil else { return nil }
        return Double(parts.map { $0.filter { !".,".contains($0) } }.joined(separator: ".")).flatMap { $0.isFinite ? $0 : nil }
    }

    public static func convert(_ value: Double, from: MeasureUnit, to: MeasureUnit) -> Double? {
        guard from.quantity == to.quantity else { return nil }
        let result: Double
        if from.quantity == .fuel {
            let base = from.factor < 0 ? -from.factor / value : value * from.factor
            result = to.factor < 0 ? -to.factor / base : base / to.factor
        } else {
            let base = value * from.factor + from.offset - to.offset
            // What is left of zero kelvin or of 32 °F is a rounding error.
            result = from.offset != to.offset && abs(base) < 1e-9 ? 0 : base / to.factor
        }
        return result.isFinite ? result : nil
    }

    /// The asked unit alone, or the value in every other unit of its kind.
    public static func results(_ query: Query, rates: ExchangeRates? = nil) -> [Result] {
        let targets: [MeasureUnit]
        if let to = query.to { targets = [to] }
        else if query.from.quantity == .currency {
            targets = ["TRY", "USD", "EUR", "GBP", "CHF", "JPY"].compactMap { unit($0, rates: rates) }.filter { $0.symbol != query.from.symbol }
        } else { targets = units.filter { $0.quantity == query.from.quantity && $0.symbol != query.from.symbol } }
        return targets.compactMap { unit in convert(query.value, from: query.from, to: unit).map { Result(value: $0, unit: unit) } }
    }

    public static func format(_ value: Double, currency: Bool = false, locale: Locale) -> String {
        // Two decimals would leave nothing of a rupiah.
        if currency { return value.formatted(.number.precision(value != 0 && abs(value) < 1 ? .significantDigits(2...4) : .fractionLength(2)).locale(locale)) }
        if value != 0, abs(value) >= 1e12 || abs(value) < 1e-4 { return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...6)).locale(locale)) }
        // A value that comes out even is shown whole, such as 123,456.78; the others are rounded.
        let whole = value.formatted(.number.precision(.significantDigits(1...12)).locale(locale))
        if whole.filter(\.isNumber).count <= 9 { return whole }
        return value.formatted(.number.precision(abs(value) < 1e5 ? .significantDigits(1...7) : .fractionLength(0...2)).locale(locale))
    }
}
