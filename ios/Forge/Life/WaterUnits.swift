import Foundation

/// Water in the user's units. Stored as millilitres (`water_ml`, unit "ml") as before; shown and
/// entered in US fluid ounces when "Pounds and inches" (AppModel.useLbs, UserDefaults "useLbs") is on.
enum WaterUnits {
    static let mlPerFlOz = 29.5735295625

    /// The same setting as `AppModel.useLbs` (default on), readable from pure code and widgets' host.
    static var imperial: Bool { UserDefaults.standard.object(forKey: "useLbs") as? Bool ?? true }

    static func unit(imperial: Bool) -> String { imperial ? "fl oz" : "ml" }

    /// Millilitres in the display unit.
    static func display(ml: Double, imperial: Bool) -> Double { imperial ? ml / mlPerFlOz : ml }

    /// A typed amount in the display unit, back to millilitres for storage.
    static func toMl(_ value: Double, imperial: Bool) -> Double { imperial ? value * mlPerFlOz : value }

    /// "64 fl oz" / "1900 ml" (whole numbers: nobody counts tenths of an ounce of water).
    static func text(ml: Double, imperial: Bool) -> String {
        "\(Int(display(ml: ml, imperial: imperial).rounded())) \(unit(imperial: imperial))"
    }

    /// Whole-number amount in the display unit ("64").
    static func number(ml: Double, imperial: Bool) -> String { "\(Int(display(ml: ml, imperial: imperial).rounded()))" }

    /// Quick-add buttons in the display unit: 8 / 16 / 24 fl oz, or 250 / 500 / 750 ml.
    static func quickAmounts(imperial: Bool) -> [Double] { imperial ? [8, 16, 24] : [250, 500, 750] }

    /// True for a stored unit that is millilitres.
    static func isMl(_ unit: String?) -> Bool { unit?.lowercased() == "ml" }
}
