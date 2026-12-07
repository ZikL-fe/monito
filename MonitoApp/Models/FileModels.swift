import Foundation

public struct RemoteFileItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var isDirectory: Bool
    public var isSymlink: Bool
    public var size: Int64
    public var modifiedAt: Date?
    public var permissions: String
    public var owner: String

    public init(
        name: String,
        path: String,
        isDirectory: Bool,
        isSymlink: Bool = false,
        size: Int64 = 0,
        modifiedAt: Date? = nil,
        permissions: String = "",
        owner: String = ""
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modifiedAt = modifiedAt
        self.permissions = permissions
        self.owner = owner
    }

    public var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }

    public var isImage: Bool {
        ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "svg"].contains(fileExtension)
    }

    public var isTextEditable: Bool {
        if isDirectory { return false }
        let knownNames = ["dockerfile", "makefile", "nginx.conf", ".env", ".gitignore", "caddyfile"]
        if knownNames.contains(name.lowercased()) { return true }
        let textExts = [
            "txt", "md", "json", "yaml", "yml", "toml", "ini", "conf", "cfg", "env",
            "sh", "bash", "zsh", "py", "go", "rs", "swift", "js", "ts", "tsx", "jsx",
            "html", "css", "xml", "sql", "log", "service", "socket", "nginx", "properties"
        ]
        return textExts.contains(fileExtension) || fileExtension.isEmpty
    }

    public var semanticIcon: (symbol: String, overlay: String?) {
        if isDirectory {
            switch name.lowercased() {
            case "boot": return ("folder.fill", "power")
            case "dev": return ("folder.fill", "cpu")
            case "etc": return ("folder.fill", "slider.horizontal.3")
            case "home", "users": return ("folder.fill", "house.fill")
            case "mnt", "media": return ("folder.fill", "lock.fill")
            case "opt": return ("folder.fill", "cube.fill")
            case "proc": return ("folder.fill", "waveform.path.ecg")
            case "root": return ("folder.fill", "person.badge.key.fill")
            case "tmp": return ("folder.fill", "clock")
            case "var", "log": return ("folder.fill", "doc.text")
            default: return ("folder.fill", nil)
            }
        }
        if isImage { return ("photo.fill", nil) }
        if ["zip", "tar", "gz", "bz2", "xz", "7z", "rar"].contains(fileExtension) {
            return ("archivebox.fill", nil)
        }
        if ["sh", "py", "go", "rs", "js", "ts", "json", "yaml", "yml", "conf", "toml"].contains(fileExtension) {
            return ("doc.text.fill", nil)
        }
        return ("doc.fill", nil)
    }
}

public enum FileViewMode: String, Codable, CaseIterable, Sendable {
    case list
    case grid
}

public enum UploadConflictAction: String, CaseIterable, Identifiable, Sendable {
    case ask
    case overwrite
    case skip
    case rename

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ask: return "每次询问"
        case .overwrite: return "覆盖同名文件"
        case .skip: return "跳过上传"
        case .rename: return "自动重命名保留两者"
        }
    }
}

public enum RemotePathHelper {
    public static func normalize(_ path: String) -> String {
        var clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "/" }
        while clean.contains("//") {
            clean = clean.replacingOccurrences(of: "//", with: "/")
        }
        if clean.count > 1 && clean.hasSuffix("/") {
            clean.removeLast()
        }
        return clean
    }

    public static func join(_ base: String, _ name: String) -> String {
        let normalized = normalize(base)
        let trimmedName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedName.isEmpty { return normalized }
        if normalized == "/" { return "/\(trimmedName)" }
        return "\(normalized)/\(trimmedName)"
    }

    public static func parent(of path: String) -> String {
        let normalized = normalize(path)
        if normalized == "/" { return "/" }
        let comps = normalized.split(separator: "/").dropLast()
        return comps.isEmpty ? "/" : "/" + comps.joined(separator: "/")
    }

    public static func renamedPath(for path: String, existingNames: Set<String>) -> String {
        let dir = parent(of: path)
        let fileName = (path as NSString).lastPathComponent
        let stem = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var index = 1
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            if !existingNames.contains(candidateName) {
                return join(dir, candidateName)
            }
            index += 1
        }
    }
}
