import Foundation

/// App 级绑定：只记住「上次连上的那张卡」，不依赖系统蓝牙配对。
/// 地址用卡片广播里的 MAC；peripheral UUID 是 iOS 给这张卡的稳定标识，
/// 留给以后自建 GATT / restore 用。
struct CardBinding: Codable, Equatable {
    var name: String
    var address: String?
    var peripheralUUID: String?
    var serial: String?
    var lastConnectedAt: Date

    var serialSuffix: String {
        let value = serial ?? address ?? ""
        return String(value.suffix(4))
    }

    var subtitle: String {
        if let address, !address.isEmpty {
            return "已绑定 · MAC ····\(String(address.suffix(5)))"
        }
        if peripheralUUID != nil {
            return "已绑定 · 系统设备"
        }
        return "已绑定"
    }
}

enum CardBindingStore {
    static let key = "card.binding.v1"
    static let peripheralKey = "card.peripheral.uuid"

    static func load(_ defaults: UserDefaults = .standard) -> CardBinding? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CardBinding.self, from: data)
    }

    static func save(_ binding: CardBinding, _ defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(binding) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: peripheralKey)
    }
}
