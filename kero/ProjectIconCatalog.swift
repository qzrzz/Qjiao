import AppKit

/// 预置图标缩略图缓存：跨选择器复用，避免滚动时反复读盘/解码 SVG。
enum ProjectIconThumbnailCache {
    private static let images = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()
    private(set) static var cacheVersion: UInt64 = 0

    /// 清理所有图片与模板缓存，确保图标更新后及时重新渲染。
    static func clearCache() {
        cacheVersion &+= 1
        images.removeAllObjects()
    }

    private static func key(for preset: ProjectPresetIcon, pointSize: CGFloat, isDarkMode: Bool) -> String {
        let sizeKey = String(format: "%.1f", pointSize)
        let darkSuffix = isDarkMode ? "@dark" : ""
        switch preset {
        case .material(let name):
            return "m:\(name)@\(sizeKey)\(darkSuffix)"
        case .bundled(let fileName):
            return "b:\(fileName)@\(sizeKey)\(darkSuffix)"
        }
    }

    /// 用户文件图标缓存（无 template 标记）。
    static func cachedFile(for key: String) -> NSImage? {
        images.object(forKey: key as NSString)
    }

    static func storeFile(_ image: NSImage, for key: String) {
        images.setObject(image, forKey: key as NSString)
    }

    /// 主线程解析 URL + template 标记；磁盘解码放到后台。
    @MainActor
    static func load(preset: ProjectPresetIcon, pointSize: CGFloat, isDarkMode: Bool) async -> NSImage? {
        let cacheKey = key(for: preset, pointSize: pointSize, isDarkMode: isDarkMode)
        if let hit = images.object(forKey: cacheKey as NSString) { return hit }

        let resolved: (url: URL, isTemplate: Bool)?
        switch preset {
        case .material(let name):
            if let url = MaterialFileIconCatalog.shared.fileURL(forIconName: name) {
                resolved = (url, false)
            } else {
                resolved = nil
            }
        case .bundled(let fileName):
            if let source = TerminalAppIconCatalog.shared.bundledIconSource(named: fileName) {
                let effectiveSource: TerminalAppIconSource
                switch source {
                case .imageFile(let path, let darkPath):
                    if isDarkMode, let darkPath {
                        effectiveSource = .imageFile(path: darkPath, darkPath: nil)
                    } else {
                        effectiveSource = .imageFile(path: path, darkPath: nil)
                    }
                case .material:
                    effectiveSource = source
                }
                if case .imageFile(let finalPath, _) = effectiveSource {
                    let url = URL(fileURLWithPath: finalPath)
                    let isTemplate = TerminalAppIconCatalog.shared.isBundledFileTemplate(fileName)
                    resolved = (url, isTemplate)
                } else {
                    resolved = nil
                }
            } else {
                resolved = nil
            }
        }

        guard let resolved else { return nil }
        let url = resolved.url
        let isTemplate = resolved.isTemplate
        let size = pointSize
        let version = cacheVersion

        let image = await Task.detached(priority: .utility) {
            MaterialFileIconCatalog.loadSizedImage(at: url, pointSize: size)
        }.value

        guard let image, !Task.isCancelled else { return nil }
        image.isTemplate = isTemplate
        if cacheVersion == version {
            images.setObject(image, forKey: cacheKey as NSString)
        }
        return image
    }
}

/// 预置图标分组：品牌资源与 Material Icon Theme。
enum PresetIconGroup: String, CaseIterable, Identifiable {
    case brands
    case material

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brands: return "Brands"
        case .material: return "Material"
        }
    }

    var systemImage: String {
        switch self {
        case .brands: return "app.badge"
        case .material: return "doc.richtext"
        }
    }
}

/// 预置网格条目；列表在首次访问时构建一次。
struct ProjectPresetGridItem: Identifiable, Hashable {
    let id: String
    let preset: ProjectPresetIcon
    let label: String
}

/// 预置 Brands / Material 条目缓存，避免选择器 body 反复 map 上千项。
@MainActor
enum ProjectPresetItemCatalog {
    static let brands: [ProjectPresetGridItem] = {
        let catalog = TerminalAppIconCatalog.shared
        let labels = catalog.bundledFileLabels
        return catalog.bundledIconFileNames().map { fileName in
            let bare = (fileName as NSString).deletingPathExtension
            let label = labels[fileName]
                ?? labels[(fileName as NSString).lastPathComponent]
                ?? bare.replacingOccurrences(of: "bxl-", with: "")
            return ProjectPresetGridItem(
                id: "bundled:\(fileName)",
                preset: .bundled(fileName),
                label: label
            )
        }
    }()

    static let material: [ProjectPresetGridItem] = {
        MaterialFileIconCatalog.shared.allIconNames.map { name in
            ProjectPresetGridItem(
                id: "material:\(name)",
                preset: .material(name),
                label: name
            )
        }
    }()

    static func items(in group: PresetIconGroup) -> [ProjectPresetGridItem] {
        switch group {
        case .brands: return brands
        case .material: return material
        }
    }

    static func filter(_ query: String, in group: PresetIconGroup) -> [ProjectPresetGridItem] {
        let base = items(in: group)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        let tokens = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map { String($0).lowercased() }
        return base.filter { item in
            let haystack = "\(item.label) \(item.id)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }
}

// MARK: - Categories

/// SF Symbol 浏览分类。`suggested` / `all` 为虚拟筛选，其余为名称规则归类。
enum SFSymbolCategory: String, CaseIterable, Identifiable {
    case suggested
    case all
    case coding
    case arrows
    case communication
    case weather
    case devices
    case transportation
    case people
    case health
    case nature
    case commerce
    case media
    case gaming
    case maps
    case time
    case security
    case connectivity
    case objects
    case editing
    case text
    case math
    case indices
    case system
    case shapes
    case other

    var id: String { rawValue }

    /// 侧栏标题。
    var title: String {
        switch self {
        case .suggested: return "Suggested"
        case .all: return "All"
        case .coding: return "Coding"
        case .arrows: return "Arrows"
        case .communication: return "Communication"
        case .weather: return "Weather"
        case .devices: return "Devices"
        case .transportation: return "Transport"
        case .people: return "People"
        case .health: return "Health"
        case .nature: return "Nature"
        case .commerce: return "Commerce"
        case .media: return "Media"
        case .gaming: return "Gaming"
        case .maps: return "Maps"
        case .time: return "Time"
        case .security: return "Security"
        case .connectivity: return "Network"
        case .objects: return "Objects"
        case .editing: return "Editing"
        case .text: return "Text"
        case .math: return "Math"
        case .indices: return "Indices"
        case .system: return "System"
        case .shapes: return "Shapes"
        case .other: return "Other"
        }
    }

    /// 分类行左侧示意图标。
    var systemImage: String {
        switch self {
        case .suggested: return "star"
        case .all: return "square.grid.2x2"
        case .coding: return "chevron.left.forwardslash.chevron.right"
        case .arrows: return "arrow.left.arrow.right"
        case .communication: return "bubble.left.and.bubble.right"
        case .weather: return "cloud.sun"
        case .devices: return "desktopcomputer"
        case .transportation: return "car"
        case .people: return "person.2"
        case .health: return "heart"
        case .nature: return "leaf"
        case .commerce: return "cart"
        case .media: return "play.circle"
        case .gaming: return "gamecontroller"
        case .maps: return "map"
        case .time: return "clock"
        case .security: return "lock"
        case .connectivity: return "wifi"
        case .objects: return "shippingbox"
        case .editing: return "paintbrush"
        case .text: return "textformat"
        case .math: return "function"
        case .indices: return "number"
        case .system: return "gearshape"
        case .shapes: return "circle.grid.cross"
        case .other: return "ellipsis.circle"
        }
    }

    /// 规则归类用的分类顺序（先匹配优先；Shapes 等宽泛类靠后）。
    nonisolated static let assignmentOrder: [SFSymbolCategory] = [
        .coding,
        .arrows,
        .communication,
        .weather,
        .devices,
        .transportation,
        .people,
        .health,
        .nature,
        .commerce,
        .media,
        .gaming,
        .maps,
        .time,
        .security,
        .connectivity,
        .objects,
        .editing,
        .text,
        .math,
        .indices,
        .system,
        .shapes,
    ]

    /// 名称中命中任一词缀则归入此类（按 `assignmentOrder` 首次命中生效）。
    nonisolated var matchTokens: [String] {
        switch self {
        case .suggested, .all, .other:
            return []
        case .coding:
            return [
                "terminal", "swift", "hammer", "cpu", "memorychip", "server",
                "externaldrive", "internaldrive", "command", "curlybraces",
                "function", "chevron.left.forwardslash", "applescript",
                "laptopcomputer", "desktopcomputer", "keyboard",
            ]
        case .arrows:
            return [
                "arrow", "chevron", "arrowshape", "arrowtriangle",
                "return", "forward", "backward", "increase", "decrease",
            ]
        case .communication:
            return [
                "phone", "message", "mail", "envelope", "bubble", "mic",
                "video", "ellipsis.bubble", "recordingtape", "megaphone",
                "bell", "antenna",
            ]
        case .weather:
            return [
                "sun", "moon", "cloud", "rain", "snow", "wind", "bolt",
                "thermometer", "hurricane", "tornado", "humidity", "rainbow",
                "aqi", "carbon", "smoke", "fog", "haze", "snowflake",
            ]
        case .devices:
            return [
                "iphone", "ipad", "macbook", "macpro", "macmini", "macstudio",
                "imac", "applewatch", "airpods", "homepod", "appletv", "tv",
                "display", "desktopcomputer", "laptopcomputer", "pc",
                "headphones", "hifispeaker", "printer", "faxmachine", "scanner",
                "flipphone", "candybarphone", "vision", "headset", "beats",
            ]
        case .transportation:
            return [
                "car", "bus", "tram", "train", "airplane", "bicycle", "scooter",
                "fuel", "ferry", "sailboat", "truck", "suv", "box.truck",
                "cablecar", "figure.walk", "figure.run", "parkingsign",
                "steeringwheel", "engine", "ev.", "road", "traffic",
                "convertible", "carseat", "pedestrian", "motorcycle",
            ]
        case .people:
            return [
                "person", "figure", "hand", "eye", "ear", "brain", "face",
                "mustache", "nose", "mouth", "teeth", "beard", "eyebrow",
                "tshirt", "shoe", "comb", "head.profile",
            ]
        case .health:
            return [
                "heart", "cross.case", "pills", "stethoscope", "syringe",
                "allergens", "medical", "ivfluid", "staroflife", "waveform.path.ecg",
                "bed.double", "cross", "bandage", "facemask", "lungs",
                "blood", "microbe",
            ]
        case .nature:
            return [
                "leaf", "tree", "flame", "drop", "water", "mountain", "fish",
                "bird", "pawprint", "carrot", "camera.macro", "fossil",
                "laurel", "humidity", "tortoise", "lizard", "ant", "ladybug",
                "atom", "globe.americas", "globe.europe", "globe.asia",
            ]
        case .commerce:
            return [
                "cart", "bag", "creditcard", "banknote", "dollarsign", "yensign",
                "sterlingsign", "eurosign", "cent", "bitcoinsign", "dongsign",
                "francsign", "guaranisign", "kipsign", "livresign", "manatsign",
                "millsign", "nairasign", "pesetasign", "pesosign", "rublesign",
                "rupeesign", "shekelsign", "tengesign", "tugriksign", "won",
                "baht", "lari", "hryvnia", "colon", "cruzeiro", "tugrik",
                "swedishkrona", "danishkrone", "norwegiankrone", "polishzloty",
                "brazilianreal", "chineseyuan", "indianrupee", "australiandollar",
                "storefront", "giftcard", "barcode", "qrcode",
            ]
        case .media:
            return [
                "play", "pause", "stop", "record", "backward.end", "forward.end",
                "music", "photo", "camera", "film", "speaker", "waveform",
                "guitars", "pianokeys", "tuningfork", "opticaldisc", "tv.music",
                "movie", "livephoto", "panorama", "rectangle.stack", "shuffle",
                "repeat", "caption", "subtitle", "airplay",
            ]
        case .gaming:
            return [
                "gamecontroller", "dice", "flag.checkered", "arcade",
                "l.joystick", "r.joystick", "l.button", "r.button",
                "button.horizontal", "button.rounded", "circle.circle",
                "dpad", "ps.button", "xbox",
            ]
        case .maps:
            return [
                "map", "location", "mappin", "signpost", "globe", "compass",
                "binoculars", "point.topleft", "road.lanes", "fence",
            ]
        case .time:
            return [
                "clock", "timer", "alarm", "stopwatch", "hourglass", "calendar",
                "deskclock",
            ]
        case .security:
            return [
                "lock", "key", "shield", "touchid", "faceid", "opticid",
                "key.horizontal", "key.radiowaves", "lock.rectangle",
                "lock.square", "lock.triangle", "lock.doc", "lock.icloud",
                "checkmark.shield", "xmark.shield", "firewall",
            ]
        case .connectivity:
            return [
                "wifi", "bluetooth", "personalhotspot", "link", "cable",
                "network", "antenna.radiowaves", "dot.radiowaves", "bonjour",
                "wave.3", "externaldrive.connected", "cable.connector",
            ]
        case .objects:
            return [
                "folder", "doc", "book", "tray", "archivebox", "shippingbox",
                "cube", "gift", "tag", "paperclip", "tray.full", "tray.2",
                "newspaper", "note", "scroll", "backpack", "briefcase",
                "suitcase", "basket", "washer", "dryer", "dishwasher",
                "oven", "stove", "microwave", "refrigerator", "toilet",
                "sink", "shower", "bathtub", "lamp", "lightbulb", "fan",
                "air.conditioner", "humidifier", "dehumidifier", "spigot",
                "poweroutlet", "powercord", "lightswitch", "button.programmable",
                "sensor", "cabinet", "chair", "sofa", "table", "fireplace",
                "window", "door", "stairs", "house", "building", "storefront",
                "tent", "cup.and.saucer", "mug", "wineglass", "fork.knife",
                "takeoutbag", "popcorn", "birthday.cake",
            ]
        case .editing:
            return [
                "pencil", "paintbrush", "highlighter", "crop", "slider",
                "wand", "scissors", "lasso", "scribble", "eraser", "ruler",
                "level", "rotate", "perspective", "skew", "loupe",
                "selection", "aspectratio", "rectangle.dashed",
            ]
        case .text:
            return [
                "text", "character", "quote", "bold", "italic", "underline",
                "strikethrough", "list", "paragraph", "textformat", "a.magnify",
                "fleuron", "signature", "bookmark", "spellcheck",
            ]
        case .math:
            return [
                "plus", "minus", "multiply", "divide", "equal", "function",
                "sum", "x.squareroot", "number", "percent", "angle",
                "compass.drawing", "average", "sigma",
            ]
        case .indices:
            // 数字 / 字母索引类符号（0.circle、a.square 等）。
            return []
        case .system:
            return [
                "gear", "switch", "power", "command", "option", "control",
                "eject", "sidebar", "menubar", "dock", "rectangle.split",
                "uiwindow", "macwindow", "filemenu", "lines.measurement",
                "info.circle", "questionmark", "exclamationmark", "plus.circle",
                "minus.circle", "xmark", "checkmark", "asterisk",
            ]
        case .shapes:
            return [
                "circle", "square", "triangle", "hexagon", "diamond", "oval",
                "rectangle", "capsule", "seal", "pentagon", "octagon",
                "rhombus", "seal.fill", "app", "button.roundedtop",
            ]
        }
    }

    /// 是否匹配给定 SF Symbol 名称。
    nonisolated func matches(_ name: String) -> Bool {
        if self == .indices {
            return Self.isIndexSymbol(name)
        }
        let tokens = matchTokens
        guard !tokens.isEmpty else { return false }
        for token in tokens {
            if Self.name(name, matchesToken: token) {
                return true
            }
        }
        return false
    }

    /// token 作为完整段、前缀或子串命中（小写比较）。
    private nonisolated static func name(_ name: String, matchesToken token: String) -> Bool {
        let n = name.lowercased()
        let t = token.lowercased()
        if n == t || n.hasPrefix(t + ".") || n.contains("." + t + ".") || n.hasSuffix("." + t) {
            return true
        }
        // 允许 "chevron.left.forwardslash" 这类多段 token。
        if t.contains(".") {
            return n.contains(t)
        }
        // 单词级 contains，避免过短误伤；长度 ≥ 3 才做裸 contains。
        if t.count >= 3, n.contains(t) {
            return true
        }
        return false
    }

    /// 形如 `12.circle` / `a.square.fill` 的索引符号。
    private nonisolated static func isIndexSymbol(_ name: String) -> Bool {
        let head = name.split(separator: ".", maxSplits: 1).first.map(String.init) ?? name
        if head.allSatisfy(\.isNumber) { return true }
        if head.count == 1, head.first?.isLetter == true { return true }
        // 01.circle.hi 这类本地化变体。
        if head.count == 2, head.allSatisfy(\.isNumber) { return true }
        return false
    }
}

// MARK: - SF Symbol catalog

/// 打包的 SF Symbol 名称目录，供图标选择器离线完整浏览与分类。
@MainActor
final class SFSymbolCatalog {
    static let shared = SFSymbolCatalog()

    /// 适合作为项目图标的常用推荐。
    nonisolated static let suggestedNames: [String] = [
        "folder",
        "folder.fill",
        "terminal",
        "chevron.left.forwardslash.chevron.right",
        "swift",
        "hammer",
        "globe",
        "app",
        "shippingbox",
        "server.rack",
        "cpu",
        "memorychip",
        "doc.text",
        "book",
        "star",
        "heart",
        "bolt",
        "leaf",
        "flame",
        "puzzlepiece",
        "cube",
        "archivebox",
        "tray.full",
        "paintbrush",
        "wand.and.stars",
        "gearshape",
        "command",
        "keyboard",
        "network",
        "antenna.radiowaves.left.and.right",
        "externaldrive",
        "internaldrive",
        "cloud",
        "lock",
        "key",
        "person.2",
        "building.2",
        "map",
        "flag",
        "tag",
        "bell",
        "bubble.left.and.bubble.right",
        "chart.bar",
        "chart.line.uptrend.xyaxis",
        "photo",
        "music.note",
        "gamecontroller",
        "car",
        "airplane",
        "bicycle",
    ]

    private(set) var isLoaded = false
    private var namesByCategoryCache: [SFSymbolCategory: [String]] = [:]
    private var loading: Task<[SFSymbolCategory: [String]], Never>?

    private init() {}

    /// 后台异步装载全量 SF Symbol 分类索引。
    func loadCatalogIfNeeded() async {
        guard !isLoaded else { return }
        if let loading {
            namesByCategoryCache = await loading.value
            isLoaded = true
            return
        }
        let task = Task.detached(priority: .utility) {
            let names: [String]
            if let url = Bundle.main.url(forResource: "SFSymbolCatalog", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                names = object.keys.sorted()
            } else {
                names = []
            }

            var map: [SFSymbolCategory: [String]] = [:]
            for category in SFSymbolCategory.allCases {
                map[category] = []
            }
            map[.suggested] = Self.suggestedNames
            map[.all] = names

            for name in names {
                var assigned: SFSymbolCategory = .other
                for category in SFSymbolCategory.assignmentOrder {
                    if category.matches(name) {
                        assigned = category
                        break
                    }
                }
                map[assigned, default: []].append(name)
            }
            return map
        }
        loading = task
        namesByCategoryCache = await task.value
        isLoaded = true
        loading = nil
    }

    /// 指定分类下的符号数量。
    func count(in category: SFSymbolCategory) -> Int {
        if category == .suggested { return Self.suggestedNames.count }
        if !isLoaded {
            if category == .all { return Self.suggestedNames.count }
            return 0
        }
        return namesByCategoryCache[category]?.count ?? 0
    }

    /// 在分类内按查询过滤；空查询返回该分类完整列表。多词空格分隔，要求全部命中。
    func filter(_ query: String, in category: SFSymbolCategory) -> [String] {
        let base: [String]
        if category == .suggested {
            base = Self.suggestedNames
        } else if isLoaded {
            base = namesByCategoryCache[category] ?? []
        } else {
            base = Self.suggestedNames
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return base }
        let tokens = trimmed
            .split(whereSeparator: \.isWhitespace)
            .map { String($0).lowercased() }
        guard !tokens.isEmpty else { return base }
        return base.filter { name in
            let lower = name.lowercased()
            return tokens.allSatisfy { lower.contains($0) }
        }
    }
}
