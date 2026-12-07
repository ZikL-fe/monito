import SwiftUI

// MARK: - Real OS Icon Catalog & View

public struct RealOSIconDescriptor: Sendable, Hashable {
    public let assetName: String
    public let displayName: String
    public let brandHex: String
    public let isTemplate: Bool

    public init(
        assetName: String,
        displayName: String,
        brandHex: String,
        isTemplate: Bool = false
    ) {
        self.assetName = assetName
        self.displayName = displayName
        self.brandHex = brandHex
        self.isTemplate = isTemplate
    }
}

public enum RealOSIconCatalog {
    public static let supportedAssetNames: [String] = [
        "os_debian",
        "os_ubuntu",
        "os_centos",
        "os_rocky",
        "os_alma",
        "os_alpine",
        "os_arch",
        "os_fedora",
        "os_opensuse",
        "os_kali",
        "os_windows",
        "os_macos",
        "os_freebsd",
        "os_openbsd",
        "os_netbsd",
        "os_bsd",
        "os_openwrt",
        "os_redhat",
        "os_oracle",
        "os_gentoo",
        "os_nixos",
        "os_manjaro",
        "os_mint",
        "os_raspberrypi",
        "os_proxmox",
        "os_synology",
        "os_void",
        "os_endeavour",
        "os_linux"
    ]

    public static let supportedDistros: [String] = [
        "debian", "ubuntu", "centos", "rocky", "alma", "alpine", "arch",
        "fedora", "opensuse", "kali", "windows", "macos", "freebsd",
        "openbsd", "netbsd", "bsd", "openwrt", "redhat", "oracle",
        "gentoo", "nixos", "manjaro", "mint", "raspberrypi", "proxmox",
        "synology", "void", "endeavour", "linux"
    ]

    private struct Rule {
        let keywords: [String]
        let descriptor: RealOSIconDescriptor
    }

    // Ordered from most specific to generic so derivative distros match before base OSes
    // and "darwin" matches macOS before "win" matches Windows.
    private static let rules: [Rule] = [
        Rule(
            keywords: ["proxmox", "pve"],
            descriptor: RealOSIconDescriptor(assetName: "os_proxmox", displayName: "Proxmox VE", brandHex: "#E57000")
        ),
        Rule(
            keywords: ["synology", "dsm"],
            descriptor: RealOSIconDescriptor(assetName: "os_synology", displayName: "Synology DSM", brandHex: "#8E959E")
        ),
        Rule(
            keywords: ["openwrt", "immortalwrt", "istoreos", "lede"],
            descriptor: RealOSIconDescriptor(assetName: "os_openwrt", displayName: "OpenWrt", brandHex: "#00B5E2")
        ),
        Rule(
            keywords: ["raspbian", "raspberry"],
            descriptor: RealOSIconDescriptor(assetName: "os_raspberrypi", displayName: "Raspberry Pi OS", brandHex: "#A22846")
        ),
        Rule(
            keywords: ["rocky"],
            descriptor: RealOSIconDescriptor(assetName: "os_rocky", displayName: "Rocky Linux", brandHex: "#10B981")
        ),
        Rule(
            keywords: ["alma"],
            descriptor: RealOSIconDescriptor(assetName: "os_alma", displayName: "AlmaLinux", brandHex: "#0F4266")
        ),
        Rule(
            keywords: ["alpine"],
            descriptor: RealOSIconDescriptor(assetName: "os_alpine", displayName: "Alpine Linux", brandHex: "#1E88C7")
        ),
        Rule(
            keywords: ["centos"],
            descriptor: RealOSIconDescriptor(assetName: "os_centos", displayName: "CentOS", brandHex: "#932279")
        ),
        Rule(
            keywords: ["kali"],
            descriptor: RealOSIconDescriptor(assetName: "os_kali", displayName: "Kali Linux", brandHex: "#2777FF")
        ),
        Rule(
            keywords: ["opensuse", "suse", "sles"],
            descriptor: RealOSIconDescriptor(assetName: "os_opensuse", displayName: "openSUSE", brandHex: "#73BA25")
        ),
        Rule(
            keywords: ["fedora"],
            descriptor: RealOSIconDescriptor(assetName: "os_fedora", displayName: "Fedora", brandHex: "#51A2DA")
        ),
        Rule(
            keywords: ["redhat", "red hat", "rhel"],
            descriptor: RealOSIconDescriptor(assetName: "os_redhat", displayName: "Red Hat", brandHex: "#EE0000")
        ),
        Rule(
            keywords: ["oracle"],
            descriptor: RealOSIconDescriptor(assetName: "os_oracle", displayName: "Oracle Linux", brandHex: "#EA1B22")
        ),
        Rule(
            keywords: ["manjaro"],
            descriptor: RealOSIconDescriptor(assetName: "os_manjaro", displayName: "Manjaro", brandHex: "#35BFA4")
        ),
        Rule(
            keywords: ["endeavour"],
            descriptor: RealOSIconDescriptor(assetName: "os_endeavour", displayName: "EndeavourOS", brandHex: "#7F7FFF")
        ),
        Rule(
            keywords: ["arch"],
            descriptor: RealOSIconDescriptor(assetName: "os_arch", displayName: "Arch Linux", brandHex: "#1791CF")
        ),
        Rule(
            keywords: ["mint"],
            descriptor: RealOSIconDescriptor(assetName: "os_mint", displayName: "Linux Mint", brandHex: "#86BE43")
        ),
        Rule(
            keywords: ["gentoo"],
            descriptor: RealOSIconDescriptor(assetName: "os_gentoo", displayName: "Gentoo", brandHex: "#54487A")
        ),
        Rule(
            keywords: ["nixos", "nix os"],
            descriptor: RealOSIconDescriptor(assetName: "os_nixos", displayName: "NixOS", brandHex: "#7EBAE4")
        ),
        Rule(
            keywords: ["void"],
            descriptor: RealOSIconDescriptor(assetName: "os_void", displayName: "Void Linux", brandHex: "#478061")
        ),
        Rule(
            keywords: ["ubuntu", "kubuntu", "xubuntu", "lubuntu", "pop!_os", "pop_os"],
            descriptor: RealOSIconDescriptor(assetName: "os_ubuntu", displayName: "Ubuntu", brandHex: "#E95420")
        ),
        Rule(
            keywords: ["debian", "armbian", "deepin", "uos"],
            descriptor: RealOSIconDescriptor(assetName: "os_debian", displayName: "Debian", brandHex: "#A80030")
        ),
        Rule(
            keywords: ["freebsd"],
            descriptor: RealOSIconDescriptor(assetName: "os_freebsd", displayName: "FreeBSD", brandHex: "#D93832")
        ),
        Rule(
            keywords: ["openbsd"],
            descriptor: RealOSIconDescriptor(assetName: "os_openbsd", displayName: "OpenBSD", brandHex: "#EAB308")
        ),
        Rule(
            keywords: ["netbsd"],
            descriptor: RealOSIconDescriptor(assetName: "os_netbsd", displayName: "NetBSD", brandHex: "#FF6600")
        ),
        Rule(
            keywords: ["bsd"],
            descriptor: RealOSIconDescriptor(assetName: "os_bsd", displayName: "BSD", brandHex: "#D93832")
        ),
        Rule(
            keywords: ["macos", "mac os", "darwin", "os x", "osx", "apple"],
            descriptor: RealOSIconDescriptor(assetName: "os_macos", displayName: "macOS", brandHex: "#8E8E93", isTemplate: true)
        ),
        Rule(
            keywords: ["windows", "microsoft", "win32", "win64", "win10", "win11", "winserver"],
            descriptor: RealOSIconDescriptor(assetName: "os_windows", displayName: "Windows", brandHex: "#0078D4")
        ),
        Rule(
            keywords: ["linux", "gnu/", "amazon", "amzn", "euler", "anolis", "kylin"],
            descriptor: RealOSIconDescriptor(assetName: "os_linux", displayName: "Linux", brandHex: "#FCC624")
        )
    ]

    public static func resolve(osName: String, osKind: NodeOSKind? = nil) -> RealOSIconDescriptor? {
        let lower = osName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if !lower.isEmpty {
            for rule in rules {
                if rule.keywords.contains(where: { lower.contains($0) }) {
                    return rule.descriptor
                }
            }
            if lower == "win" || lower.hasPrefix("win ") || lower.hasPrefix("win-") {
                return RealOSIconDescriptor(assetName: "os_windows", displayName: "Windows", brandHex: "#0078D4")
            }
            if lower == "mac" || lower.hasPrefix("mac ") {
                return RealOSIconDescriptor(assetName: "os_macos", displayName: "macOS", brandHex: "#8E8E93", isTemplate: true)
            }
        }

        switch osKind {
        case .windows:
            return RealOSIconDescriptor(assetName: "os_windows", displayName: "Windows", brandHex: "#0078D4")
        case .macos:
            return RealOSIconDescriptor(assetName: "os_macos", displayName: "macOS", brandHex: "#8E8E93", isTemplate: true)
        case .bsd:
            return RealOSIconDescriptor(assetName: "os_bsd", displayName: "BSD", brandHex: "#D93832")
        case .linux:
            return RealOSIconDescriptor(assetName: "os_linux", displayName: "Linux", brandHex: "#FCC624")
        case .unknown, .none:
            return nil
        }
    }
}

public struct RealOSIconView: View {
    public let osName: String
    public var osKind: NodeOSKind? = nil
    public var size: CGFloat = 18
    public var monochromeTint: Color? = nil

    public init(
        osName: String,
        osKind: NodeOSKind? = nil,
        size: CGFloat = 18,
        monochromeTint: Color? = nil
    ) {
        self.osName = osName
        self.osKind = osKind
        self.size = size
        self.monochromeTint = monochromeTint
    }

    public var body: some View {
        let descriptor = RealOSIconCatalog.resolve(osName: osName, osKind: osKind)
        Group {
            if let descriptor {
                if descriptor.isTemplate {
                    let templateImage = Image(descriptor.assetName)
                        .renderingMode(.template)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                    if let monochromeTint {
                        templateImage.foregroundStyle(monochromeTint)
                    } else {
                        templateImage
                    }
                } else {
                    Image(descriptor.assetName)
                        .renderingMode(.original)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                }
            } else {
                Image(systemName: "server.rack")
                    .font(.system(size: max(10, size * 0.78), weight: .semibold))
                    .foregroundStyle(monochromeTint ?? .blue)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(descriptor?.displayName ?? (osName.isEmpty ? "OS" : osName))
    }
}

// MARK: - Real Country Flag Icon Catalog & View

public enum RealFlagIconCatalog {
    public static let supportedSquareCodes: Set<String> = [
        "ad", "ae", "af", "ag", "ai", "al", "am", "ao", "aq", "ar", "as", "at", "au", "aw", "ax", "az",
        "ba", "bb", "bd", "be", "bf", "bg", "bh", "bi", "bj", "bl", "bm", "bn", "bo", "bq", "br", "bs",
        "bt", "bv", "bw", "by", "bz", "ca", "cc", "cd", "cf", "cg", "ch", "ci", "ck", "cl", "cm", "cn",
        "co", "cp", "cr", "cu", "cv", "cw", "cx", "cy", "cz", "de", "dg", "dj", "dk", "dm", "do", "dz",
        "ec", "ee", "eg", "eh", "er", "es", "es-ct", "et", "eu", "fi", "fj", "fk", "fm", "fo", "fr", "ga",
        "gb", "gb-eng", "gb-nir", "gb-sct", "gb-wls", "gd", "ge", "gf", "gg", "gh", "gi", "gl", "gm", "gn",
        "gp", "gq", "gr", "gs", "gt", "gu", "gw", "gy", "hk", "hm", "hn", "hr", "ht", "hu", "ic", "id",
        "ie", "il", "im", "in", "io", "iq", "ir", "is", "it", "je", "jm", "jo", "jp", "ke", "kg", "kh",
        "ki", "km", "kn", "kp", "kr", "kw", "ky", "kz", "la", "lb", "lc", "li", "lk", "lr", "ls", "lt",
        "lu", "lv", "ly", "ma", "mc", "md", "me", "mf", "mg", "mh", "mk", "ml", "mm", "mn", "mo", "mp",
        "mq", "mr", "ms", "mt", "mu", "mv", "mw", "mx", "my", "mz", "na", "nc", "ne", "nf", "ng", "ni",
        "nl", "no", "np", "nr", "nu", "nz", "om", "pa", "pc", "pe", "pf", "pg", "ph", "pk", "pl", "pm",
        "pn", "pr", "ps", "pt", "pw", "py", "qa", "re", "ro", "rs", "ru", "rw", "sa", "sb", "sc", "sd",
        "se", "sg", "sh", "si", "sj", "sk", "sl", "sm", "sn", "so", "sr", "ss", "st", "sv", "sx", "sy",
        "sz", "tc", "td", "tf", "tg", "th", "tj", "tk", "tl", "tm", "tn", "to", "tr", "tt", "tv", "tw",
        "tz", "ua", "ug", "um", "un", "us", "uy", "uz", "va", "vc", "ve", "vg", "vi", "vn", "vu", "wf",
        "ws", "xk", "ye", "yt", "za", "zm", "zw"
    ]

    public static let supportedCircleCodes: Set<String> = [
        "ac", "ad", "ae", "af", "ag", "ai", "al", "am", "an", "ao", "aq", "ar", "as", "at", "au", "aw",
        "ax", "az", "ba", "bb", "bd", "be", "bf", "bg", "bh", "bi", "bj", "bl", "bm", "bn", "bo", "bq",
        "br", "bs", "bt", "bv", "bw", "by", "bz", "ca", "cc", "cd", "cf", "cg", "ch", "ci", "ck", "cl",
        "cm", "cn", "co", "cp", "cq", "cr", "cu", "cv", "cw", "cx", "cy", "cz", "de", "dg", "dj", "dk",
        "dm", "do", "dz", "ea", "ec", "ee", "eg", "eh", "er", "es", "es-ct", "et", "eu", "fi", "fj", "fk",
        "fm", "fo", "fr", "fx", "ga", "gb", "gb-eng", "gb-nir", "gb-sct", "gb-wls", "gd", "ge", "gf", "gg",
        "gh", "gi", "gl", "gm", "gn", "gp", "gq", "gr", "gs", "gt", "gu", "gw", "gy", "hk", "hm", "hn",
        "hr", "ht", "hu", "ic", "id", "ie", "il", "im", "in", "io", "iq", "ir", "is", "it", "je", "jm",
        "jo", "jp", "ke", "kg", "kh", "ki", "km", "kn", "kp", "kr", "kw", "ky", "kz", "la", "lb", "lc",
        "li", "lk", "lr", "ls", "lt", "lu", "lv", "ly", "ma", "mc", "md", "me", "mf", "mg", "mh", "mk",
        "ml", "mm", "mn", "mo", "mp", "mq", "mr", "ms", "mt", "mu", "mv", "mw", "mx", "my", "mz", "na",
        "nc", "ne", "nf", "ng", "ni", "nl", "no", "np", "nr", "nu", "nz", "om", "pa", "pe", "pf", "pg",
        "ph", "pk", "pl", "pm", "pn", "pr", "ps", "pt", "pw", "py", "qa", "re", "ro", "rs", "ru", "rw",
        "sa", "sb", "sc", "sd", "se", "sg", "sh", "si", "sj", "sk", "sl", "sm", "sn", "so", "sr", "ss",
        "st", "su", "sv", "sx", "sy", "sz", "ta", "tc", "td", "tf", "tg", "th", "tj", "tk", "tl", "tm",
        "tn", "to", "tr", "tt", "tv", "tw", "tz", "ua", "ug", "uk", "um", "un", "us", "uy", "uz", "va",
        "vc", "ve", "vg", "vi", "vn", "vu", "wf", "ws", "xk", "ye", "yt", "yu", "za", "zm", "zw"
    ]

    public static let allSupportedCodes: Set<String> = supportedSquareCodes.union(supportedCircleCodes)

    private static let aliases: [String: String] = [
        // English & 3-letter ISO aliases
        "uk": "gb",
        "en": "gb",
        "gbr": "gb",
        "great britain": "gb",
        "united kingdom": "gb",
        "england": "gb-eng",
        "scotland": "gb-sct",
        "wales": "gb-wls",
        "northern ireland": "gb-nir",
        "usa": "us",
        "america": "us",
        "united states": "us",
        "chn": "cn",
        "china": "cn",
        "prc": "cn",
        "hkg": "hk",
        "hong kong": "hk",
        "hongkong": "hk",
        "twn": "tw",
        "taiwan": "tw",
        "mac": "mo",
        "macau": "mo",
        "macao": "mo",
        "jpn": "jp",
        "japan": "jp",
        "kor": "kr",
        "korea": "kr",
        "south korea": "kr",
        "sgp": "sg",
        "singapore": "sg",
        "deu": "de",
        "ger": "de",
        "germany": "de",
        "fra": "fr",
        "france": "fr",
        "nld": "nl",
        "holland": "nl",
        "netherlands": "nl",
        "rus": "ru",
        "russia": "ru",
        "can": "ca",
        "canada": "ca",
        "aus": "au",
        "australia": "au",
        "ind": "in",
        "india": "in",
        "bra": "br",
        "brazil": "br",
        "tur": "tr",
        "turkey": "tr",
        "turkiye": "tr",
        "türkiye": "tr",
        "vnm": "vn",
        "vietnam": "vn",
        "tha": "th",
        "thailand": "th",
        "mys": "my",
        "malaysia": "my",
        "idn": "id",
        "indonesia": "id",
        "phl": "ph",
        "philippines": "ph",
        "pol": "pl",
        "poland": "pl",
        "ita": "it",
        "italy": "it",
        "esp": "es",
        "spain": "es",
        "che": "ch",
        "switzerland": "ch",
        "swe": "se",
        "sweden": "se",
        "nor": "no",
        "norway": "no",
        "fin": "fi",
        "finland": "fi",
        "dnk": "dk",
        "denmark": "dk",
        "aut": "at",
        "austria": "at",
        "bel": "be",
        "belgium": "be",
        "irl": "ie",
        "ireland": "ie",
        "prt": "pt",
        "portugal": "pt",
        "ukr": "ua",
        "ukraine": "ua",
        "are": "ae",
        "uae": "ae",
        "isr": "il",
        "israel": "il",
        "zaf": "za",
        "south africa": "za",
        "mex": "mx",
        "mexico": "mx",
        "arg": "ar",
        "argentina": "ar",
        "chl": "cl",
        "chile": "cl",
        "nzl": "nz",
        "new zealand": "nz",
        "lux": "lu",
        "luxembourg": "lu",
        "cze": "cz",
        "czechia": "cz",
        "czech republic": "cz",
        "rou": "ro",
        "romania": "ro",
        "bgr": "bg",
        "bulgaria": "bg",
        "grc": "gr",
        "greece": "gr",
        "hun": "hu",
        "hungary": "hu",
        "kaz": "kz",
        "kazakhstan": "kz",
        "europe": "eu",
        "european union": "eu",
        // Chinese region names
        "中国": "cn",
        "中国大陆": "cn",
        "香港": "hk",
        "中国香港": "hk",
        "台湾": "tw",
        "中国台湾": "tw",
        "澳门": "mo",
        "中国澳门": "mo",
        "日本": "jp",
        "韩国": "kr",
        "新加坡": "sg",
        "美国": "us",
        "英国": "gb",
        "德国": "de",
        "法国": "fr",
        "荷兰": "nl",
        "俄罗斯": "ru",
        "加拿大": "ca",
        "澳大利亚": "au",
        "澳洲": "au",
        "印度": "in",
        "巴西": "br",
        "土耳其": "tr",
        "越南": "vn",
        "泰国": "th",
        "马来西亚": "my",
        "印度尼西亚": "id",
        "印尼": "id",
        "菲律宾": "ph",
        "波兰": "pl",
        "意大利": "it",
        "西班牙": "es",
        "瑞士": "ch",
        "瑞典": "se",
        "挪威": "no",
        "芬兰": "fi",
        "丹麦": "dk",
        "奥地利": "at",
        "比利时": "be",
        "爱尔兰": "ie",
        "葡萄牙": "pt",
        "乌克兰": "ua",
        "阿联酋": "ae",
        "以色列": "il",
        "南非": "za",
        "墨西哥": "mx",
        "新西兰": "nz",
        "卢森堡": "lu"
    ]

    /// Normalizes a region string, regional-indicator emoji, country name, or ISO code into a supported asset key.
    public static func normalizeRegionCode(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Convert Unicode regional indicator flag emojis (e.g. "🇭🇰" -> "hk") into ASCII ISO alpha-2.
        let regionalScalars = trimmed.unicodeScalars.filter { $0.value >= 0x1F1E6 && $0.value <= 0x1F1FF }
        if regionalScalars.count >= 2 {
            let base: UInt32 = 0x1F1E6 - 97 // map to 'a'..'z'
            let chars = regionalScalars.prefix(2).compactMap { UnicodeScalar($0.value - base).map(Character.init) }
            if chars.count == 2 {
                let code = String(chars)
                if allSupportedCodes.contains(code) {
                    return code
                }
            }
        }

        let lower = trimmed.lowercased()
        if let mapped = aliases[lower], allSupportedCodes.contains(mapped) {
            return mapped
        }

        let normalizedSubdivision = lower.replacingOccurrences(of: "_", with: "-")
        if allSupportedCodes.contains(normalizedSubdivision) {
            return normalizedSubdivision
        }

        // Handle region prefixes like "us-west", "de-fra", "hk_bgp"
        if let separatorIndex = normalizedSubdivision.firstIndex(of: "-") {
            let prefix = String(normalizedSubdivision[..<separatorIndex])
            if let mappedPrefix = aliases[prefix], allSupportedCodes.contains(mappedPrefix) {
                return mappedPrefix
            }
            if prefix.count == 2, allSupportedCodes.contains(prefix) {
                return prefix
            }
        }

        if normalizedSubdivision.count == 2, allSupportedCodes.contains(normalizedSubdivision) {
            return normalizedSubdivision
        }

        return nil
    }

    public static func assetName(for region: String, style: FlagStyle) -> String? {
        guard let code = normalizeRegionCode(region) else { return nil }
        switch style {
        case .square:
            if supportedSquareCodes.contains(code) { return "flag_sq_\(code)" }
            if supportedCircleCodes.contains(code) { return "flag_ci_\(code)" }
            return nil
        case .circle:
            if supportedCircleCodes.contains(code) { return "flag_ci_\(code)" }
            if supportedSquareCodes.contains(code) { return "flag_sq_\(code)" }
            return nil
        }
    }
}

public struct RealFlagIconView: View {
    public let region: String
    public var style: FlagStyle = .square
    public var size: CGFloat = 28

    public init(
        region: String,
        style: FlagStyle = .square,
        size: CGFloat = 28
    ) {
        self.region = region
        self.style = style
        self.size = size
    }

    public var body: some View {
        let assetName = RealFlagIconCatalog.assetName(for: region, style: style)
        let width: CGFloat = style == .square ? (size * 1.25).rounded() : size
        let height: CGFloat = style == .square ? (size * 0.92).rounded() : size
        let cornerRadius: CGFloat = max(3, (size * 0.18).rounded())

        Group {
            if let assetName {
                if style == .circle {
                    Image(assetName)
                        .renderingMode(.original)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                        )
                } else {
                    Image(assetName)
                        .renderingMode(.original)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                        )
                }
            } else {
                fallbackBadge(width: width, height: height, cornerRadius: cornerRadius)
            }
        }
        .fixedSize()
        .accessibilityLabel(region.isEmpty ? "Unknown Region" : region)
    }

    @ViewBuilder
    private func fallbackBadge(width: CGFloat, height: CGFloat, cornerRadius: CGFloat) -> some View {
        let iconSize = max(10, min(width, height) * 0.62)
        if style == .circle {
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.08))
                Image(systemName: "globe")
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: width, height: height)
            .overlay(
                Circle()
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
            )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                Image(systemName: "globe")
                    .font(.system(size: iconSize, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: width, height: height)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
            )
        }
    }
}
