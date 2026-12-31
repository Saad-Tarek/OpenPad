// swiftc -parse-as-library ScreenControl/BatteryReading.swift MinisTests/Standalone/BatteryReadingTests.swift -o /tmp/t && /tmp/t
import Foundation

@main struct BatteryReadingTests {
    static func main() {
        var failures = 0
        func expect(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL: \(what)") } }
        // Numbers from a real iPad Pro 11" (M2).
        let real: [String: Any] = ["CycleCount": 179, "Temperature": 2289, "MaxCapacity": 100,
                                   "BatteryData": ["DesignCapacity": 7596, "NominalChargeCapacity": 7147, "AppleRawMaxCapacity": 6969, "MaxCapacity": 100]]
        let reading = BatteryReading(registry: real)
        expect(reading?.percent == 94, "health is 94, not MaxCapacity's 100")
        expect(reading?.cycles == 179, "cycles")
        expect(reading?.description.contains("22.9 °C") == true, "temperature")
        expect(BatteryReading(registry: ["DesignCapacity": 1000, "AppleRawMaxCapacity": 900])?.percent == 90, "falls back to the raw value")
        expect(BatteryReading(registry: ["DesignCapacity": 1000, "NominalChargeCapacity": 1040])?.percent == 100, "a new battery is 100 at most")
        expect(BatteryReading(registry: ["MaxCapacity": 100]) == nil, "never guesses from MaxCapacity")
        expect(BatteryReading(registry: ["DesignCapacity": 0, "NominalChargeCapacity": 5]) == nil, "no division by zero")
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
