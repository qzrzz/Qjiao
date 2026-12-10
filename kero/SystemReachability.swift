import Foundation

// MARK: - Store

enum ReachabilityStore {
    private static let sitesKey = "systemReachabilitySites"
    /// 旧版仅写在 UserDefaults；现已迁入 `AppSettings` / config.toml。
    static let legacyIntervalKey = "systemReachabilityInterval"

    static func loadSites() -> [ReachabilitySite] {
        guard let data = UserDefaults.standard.data(forKey: sitesKey),
              let sites = try? JSONDecoder().decode([ReachabilitySite].self, from: data),
              !sites.isEmpty
        else {
            return ReachabilitySite.defaults
        }
        return sites
    }

    static func saveSites(_ sites: [ReachabilitySite]) {
        guard let data = try? JSONEncoder().encode(sites) else { return }
        UserDefaults.standard.set(data, forKey: sitesKey)
    }

    /// 读取旧 UserDefaults 间隔（若有），用于一次性迁移到 config.toml。
    static func loadLegacyInterval() -> ReachabilityInterval? {
        guard let raw = UserDefaults.standard.string(forKey: legacyIntervalKey),
              let value = ReachabilityInterval(rawValue: raw)
        else {
            return nil
        }
        return value
    }

    static func clearLegacyInterval() {
        UserDefaults.standard.removeObject(forKey: legacyIntervalKey)
    }
}
