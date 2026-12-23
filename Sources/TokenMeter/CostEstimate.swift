import Foundation

enum CostEstimate {
    static let inputKey = "apiEstimate.inputPerMillion"
    static let cachedKey = "apiEstimate.cachedPerMillion"
    static let outputKey = "apiEstimate.outputPerMillion"
    static let defaultInput = 1.25
    static let defaultCached = 0.125
    static let defaultOutput = 10.0

    static func dollars(for usage: Usage, input: Double, cached: Double, output: Double) -> Double {
        let cachedTokens = min(max(usage.cached, 0), max(usage.input, 0))
        let ordinaryInput = max(0, usage.input - cachedTokens)
        return (Double(ordinaryInput) * max(0, input)
              + Double(cachedTokens) * max(0, cached)
              + Double(max(0, usage.output)) * max(0, output)) / 1_000_000
    }
}
