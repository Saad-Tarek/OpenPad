import Foundation

/// Battery health from the battery chip's own numbers. Settings shows it on newer iPads only.
struct BatteryReading: Equatable {
    let designed: Int
    let holds: Int
    let cycles: Int?
    let celsius: Double?

    /// `registry` is the iPad's IOPMPowerSource entry.
    init?(registry: [String: Any]) {
        let inner = registry["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { ((registry[key] ?? inner[key]) as? NSNumber)?.intValue }
        // Nominal is steadier than the raw value, which moves with temperature and load.
        guard let designed = number("DesignCapacity"), let holds = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity"),
              designed > 0, holds > 0 else { return nil }
        (self.designed, self.holds, cycles) = (designed, holds, number("CycleCount"))
        celsius = number("Temperature").map { Double($0) / 100 }
    }

    var percent: Int { min(100, Int((Double(holds) / Double(designed) * 100).rounded())) }

    var description: String {
        var lines = ["Battery health: \(percent)% of its original capacity (holds \(holds) of \(designed) mAh)."]
        if let cycles { lines.append("Charge cycles: \(cycles).") }
        if let celsius { lines.append(String(format: "Battery temperature now: %.1f °C.", celsius)) }
        lines.append("Read just now from the battery chip. It is the chip's estimate, so an Apple Store test may differ by a few percent.")
        return lines.joined(separator: "\n")
    }
}
