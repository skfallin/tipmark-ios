import Testing
import Foundation
@testable import Tipmark

struct CalculatorTests {
    @Test(arguments: [("2+3*4", 14.0), ("(2+3)*4", 20), ("2^3^2", 512), ("-3^2", -9), ("1,5*2", 3), ("2^-1", 0.5), ("√9+1", 4), ("2π", 2 * Double.pi), ("sin30", 0.5), ("cos(90)", 0),
        ("200+10%", 220), ("200×10%", 20), ("50%", 0.5), ("10−4÷2", 8), ("1.234,5+0,5", 1235), ("2(3+1)", 8), ("1E3", 1000), ("ln(e)", 1), ("log1000", 3), ("--2", 2),
        ("1.5+1,5", 3), (".5+0,5", 1), ("1.234,5+1.000", 2234.5), ("1.000.000", 1_000_000)])
    func values(_ s: String, _ v: Double) throws { #expect(abs(try Calculator.value(s, comma: true) - v) < 1e-9, "\(s)") }
    @Test(arguments: ["", "1/0", "2+", "(2+3", "2+3)", "*3", "√(0-1)", "1,2,3", "abc", "tan90", "9^9^9", "()", ",", "%"])
    func errors(_ s: String) { #expect(throws: CalculatorError.self) { try Calculator.value(s, comma: true) } }
    @Test func longInputDoesNotCrash() { #expect(throws: CalculatorError.self) { try Calculator.value(String(repeating: "(", count: 100_000)) } }
    @Test func resultsCanBeReused() throws {
        #expect(Calculator.text(0.1 + 0.2, comma: true) == "0,3" && Calculator.text(1234567.5, comma: true) == "1234567,5" && Calculator.text(1234567.5, comma: false) == "1234567.5")
        for c in [true, false] { for v in [1e20, -3.5e-12, 1 / 3.0, -42] { #expect(abs(try Calculator.value(Calculator.text(v, comma: c), comma: c) / v - 1) < 1e-10) } }
    }
    @Test(arguments: [("1.5*2", 3.0), ("1,234.5+0.5", 1235), ("1,234", 1234), ("1,5", 1.5), ("1,000,000", 1_000_000), ("1,000+1,5", 1001.5), ("0,125", 0.125), ("1234,567", 1234.567), ("1, 234", 1234), ("10+,500", 10.5)])
    func englishNumbers(_ s: String, _ v: Double) throws { #expect(abs(try Calculator.value(s, comma: false) - v) < 1e-9, "\(s)") }
    @Test(arguments: [("1,23.5", false), ("1.234,567", false), ("1.5,000", false), ("1,234,56", false), ("1.23,5", true), ("1,5.2", true)])
    func mixedSeparatorsAreRefused(_ s: String, _ comma: Bool) { #expect(throws: CalculatorError.self, "\(s)") { try Calculator.value(s, comma: comma) } }
    @Test func units() {
        #expect((Units.convert(100, from: UnitSpeed.kilometersPerHour, to: UnitSpeed.metersPerSecond) * 100).rounded() == 2778)
        #expect(abs(Units.convert(0, from: UnitTemperature.celsius, to: UnitTemperature.fahrenheit) - 32) < 1e-9)
        #expect(Units.all.allSatisfy { $0.units.count > 1 })
    }
    @Test func timerCountsWhilePausedAndResumed() {
        let t = Date(timeIntervalSince1970: 1000); var c = Clock(total: 60, started: t)
        #expect(c.left(t + 20) == 40 && !c.isOver(t + 20)); c.pause(t + 20)
        #expect(c.left(t + 500) == 40); c.resume(t + 500)
        #expect(c.left(t + 530) == 10 && c.end == t + 540 && c.isOver(t + 541) && c.left(t + 999) == 0)
        #expect(Clock.text(3725) == "1:02:05" && Clock.text(65) == "1:05")
    }
}
