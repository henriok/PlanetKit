import Foundation

/// Time budgets for performance checks. CI runners (virtual GPUs, shared
/// CPUs) are several times slower than a developer Mac, so budgets are
/// loosened there; regressions are still caught locally.
enum PerfBudget {
    static let factor: Double = ProcessInfo.processInfo.environment["CI"] == nil ? 1 : 4
    static func ms(_ local: Double) -> Double { local * factor }
}
