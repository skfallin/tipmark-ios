import Foundation

enum CalculatorError: LocalizedError { case broken, zero, impossible
    var errorDescription: String? { switch self { case .broken: "Espressione incompleta"; case .zero: "Non si può dividere per zero"; case .impossible: "Risultato impossibile o troppo grande" } }
}
/// Espressioni scritte all'italiana: virgola decimale, angoli in gradi, "200+10%" vale 220.
enum Calculator {
    static func value(_ s: String) throws -> Double {
        guard s.count <= 300 else { throw CalculatorError.broken }
        var p = Parser(s)
        let v = try p.sum()
        guard p.next == nil else { throw CalculatorError.broken }
        guard v.isFinite else { throw CalculatorError.impossible }
        return v
    }
    /// Il risultato come testo che si può rimettere nell'espressione.
    static func text(_ v: Double, digits: Int = 12) -> String {
        let f = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "it_IT")).grouping(.never).precision(.significantDigits(1...digits))
        return v != 0 && !(1e-6..<1e15).contains(abs(v)) ? v.formatted(f.notation(.scientific)) : v.formatted(f)
    }

    private struct Parser {
        private var c: [Character], i = 0
        init(_ s: String) {
            let dots = s.contains(",") // con la virgola decimale, i punti separano le migliaia
            c = s.compactMap { switch $0 { case " ": nil; case ".": dots ? nil : ","; case "*", "·": "×"; case "/", ":": "÷"; case "−", "–": "-"; default: $0 } }
        }
        var next: Character? { i < c.count ? c[i] : nil }
        private mutating func take(_ x: Character) -> Bool { if next == x { i += 1; return true }; return false }

        mutating func sum() throws -> Double {
            var v = try term().value
            while next == "+" || next == "-" {
                let sign: Double = take("+") ? 1 : -1; if sign < 0 { i += 1 }
                let t = try term(); v += sign * (t.percent ? v * t.value : t.value)
            }
            return v
        }
        private mutating func term() throws -> (value: Double, percent: Bool) {
            let start = i
            var v = try unary(), alone = true
            while let n = next {
                if take("×") { v *= try unary() }
                else if take("÷") { let d = try unary(); guard d != 0 else { throw CalculatorError.zero }; v /= d }
                else if n == "(" || n == "√" || n == "π" || n.isLetter || n.isNumber { v *= try power() }
                else { break }
                alone = false
            }
            return (v, alone && c[start].isNumber && c[i - 1] == "%")
        }
        private mutating func unary() throws -> Double {
            if take("-") { return -(try unary()) }
            if take("+") { return try unary() }
            return try power()
        }
        private mutating func power() throws -> Double {
            var v = try primary()
            while take("%") { v /= 100 }
            return take("^") ? pow(v, try unary()) : v
        }
        private mutating func primary() throws -> Double {
            guard let n = next else { throw CalculatorError.broken }
            if take("(") { let v = try sum(); guard take(")") else { throw CalculatorError.broken }; return v }
            if take("π") { return .pi }
            if take("√") { return try real(primary().squareRoot()) }
            for (name, f) in Self.functions where c[i...].starts(with: name) { i += name.count; return try real(f(primary())) }
            if take("e") { return M_E }
            guard n.isNumber || n == "," else { throw CalculatorError.broken }
            var s = ""
            while let d = next, d.isASCII, d.isNumber || d == "," { s.append(d == "," ? "." : d); i += 1 }
            if take("E") { s += take("-") ? "E-" : "E"; while let d = next, d.isASCII, d.isNumber { s.append(d); i += 1 } }
            guard let v = Double(s) else { throw CalculatorError.broken }
            return v
        }
        private func real(_ v: Double) throws -> Double { if v.isFinite { v } else { throw CalculatorError.impossible } }
        private static let functions: [(String, (Double) -> Double)] = [
            ("sin", { round(sin($0)) }), ("cos", { round(cos($0)) }), ("tan", { round(sin($0)) / round(cos($0)) }), ("ln", { Foundation.log($0) }), ("log", { log10($0) })]
        private static func sin(_ d: Double) -> Double { Foundation.sin(d * .pi / 180) }
        private static func cos(_ d: Double) -> Double { Foundation.cos(d * .pi / 180) }
        /// Toglie l'errore dei gradi: cos 90 dev'essere zero, non 0,00000000000000006.
        private static func round(_ v: Double) -> Double { (v * 1e14).rounded() / 1e14 }
    }
}

struct Units: Identifiable, Hashable {
    let title: String, units: [Dimension]
    var id: String { title }
    static func convert(_ v: Double, from a: Dimension, to b: Dimension) -> Double { b.converter.value(fromBaseUnitValue: a.converter.baseUnitValue(fromValue: v)) }
    static func name(_ u: Dimension) -> String {
        let f = MeasurementFormatter(); f.locale = Locale(identifier: "it_IT"); f.unitStyle = .long
        let n = f.string(from: u); return n == u.symbol ? n : "\(n) (\(u.symbol))"
    }
    static let all: [Units] = [
        Units(title: "Lunghezza", units: [UnitLength.kilometers, .meters, .centimeters, .millimeters, .micrometers, .nanometers, .miles, .yards, .feet, .inches, .nauticalMiles, .lightyears]),
        Units(title: "Peso", units: [UnitMass.kilograms, .grams, .milligrams, .micrograms, .metricTons, .pounds, .ounces]),
        Units(title: "Temperatura", units: [UnitTemperature.celsius, .fahrenheit, .kelvin]),
        Units(title: "Superficie", units: [UnitArea.squareMeters, .squareKilometers, .squareCentimeters, .hectares, .acres, .squareFeet, .squareInches]),
        Units(title: "Volume", units: [UnitVolume.liters, .milliliters, .cubicMeters, .cubicCentimeters, .cups, .fluidOunces, .pints, .gallons, .tablespoons, .teaspoons]),
        Units(title: "Velocità", units: [UnitSpeed.kilometersPerHour, .metersPerSecond, .milesPerHour, .knots]),
        Units(title: "Tempo", units: [UnitDuration.hours, .minutes, .seconds, .milliseconds, UnitDuration(symbol: "giorni", converter: UnitConverterLinear(coefficient: 86_400)), UnitDuration(symbol: "settimane", converter: UnitConverterLinear(coefficient: 604_800))]),
        Units(title: "Dati", units: [UnitInformationStorage.gigabytes, .megabytes, .kilobytes, .bytes, .bits, .terabytes, .gibibytes, .mebibytes]),
        Units(title: "Energia", units: [UnitEnergy.kilojoules, .joules, .kilocalories, .calories, .kilowattHours]),
        Units(title: "Potenza", units: [UnitPower.kilowatts, .watts, .horsepower]),
        Units(title: "Pressione", units: [UnitPressure.bars, .millibars, .hectopascals, .newtonsPerMetersSquared, .poundsForcePerSquareInch, .millimetersOfMercury]),
        Units(title: "Angolo", units: [UnitAngle.degrees, .radians, .arcMinutes, .arcSeconds, .revolutions])]
}
