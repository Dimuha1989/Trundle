import Foundation

enum UsageLevel: Equatable {
    case unknown, normal, warning, critical
}

struct Thresholds: Equatable {
    var amber: Double = 75
    var red: Double = 90

    func level(for percent: Double?) -> UsageLevel {
        guard let percent else { return .unknown }
        if percent >= red { return .critical }
        if percent >= amber { return .warning }
        return .normal
    }
}
