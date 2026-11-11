import Foundation
import UniformTypeIdentifiers

enum BridgeFSService {
    private static let defaultSkipDirs: Set<String> = [
        "node_modules", ".git", "build", "DerivedData", ".gradle", "Pods",
        ".next", "dist", "out", ".turbo", ".cache", "vendor",
    ]

    private static let sensitiveNameMatchers: [String] = [
        ".env", ".env.local", ".env.production", ".env.development",
        "id_rsa", "id_ed25519", "credentials.json", "service-account.json",
    ]

    private static let sensitiveSuffixes: [String] = [
        ".pem", ".p12", ".pfx", ".keystore", ".jks", ".mobileprovision",
    ]

    static func list(
        projectId: String,
        relPath: String,
        snapshot: PortalSnapshot,
        includeHidden: Bool,
        limit: Int
    ) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowFSBrowse else {
            return .fail("rejected_by_preference", "remote file browse disabled")
        }
        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            switch ProjectPathResolver.resolveFile(root: root, relPath: relPath) {
            case .failure(let err):
                return .fail(err.code, err.errorDescription)
            case .success(let dir):
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                    return .fail("not_found", "not a directory")
                }
                let lim = min(max(limit, 1), 500)
                guard let items = try? FileManager.default.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                    options: includeHidden ? [] : [.skipsHiddenFiles]
                ) else {
                    return .fail("failed", "cannot list directory")
                }

                let sorted = items.sorted {
                    $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
                }
                var entries: [[String: Any]] = []
                for url in sorted {
                    if entries.count >= lim { break }
                    let name = url.lastPathComponent
                    if !includeHidden, defaultSkipDirs.contains(name) { continue }
                    if isSensitive(name: name) { continue }

                    let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
                    let kind: String
                    if vals?.isDirectory == true {
                        kind = "dir"
                    } else if language(for: name) == "markdown" {
                        kind = "markdown"
                    } else {
                        kind = "file"
                    }
                    var row: [String: Any] = ["name": name, "kind": kind]
                    if let size = vals?.fileSize { row["size"] = size }
                    if let m = vals?.contentModificationDate {
                        row["mtime"] = Int(m.timeIntervalSince1970)
                    }
                    entries.append(row)
                }

                return .ok([
                    "projectId": projectId,
                    "relPath": relPath,
                    "entries": entries,
                    "nextCursor": NSNull(),
                ])
            }
        }
    }

    static func read(
        projectId: String,
        relPath: String,
        snapshot: PortalSnapshot,
        maxBytes: Int?
    ) -> BridgeCommandOutcome {
        guard Preferences.remoteAllowFSBrowse else {
            return .fail("rejected_by_preference", "remote file browse disabled")
        }
        let cap = min(max(maxBytes ?? Preferences.remoteFSMaxFileBytes, 1), Preferences.remoteFSMaxFileBytes)
        switch ProjectPathResolver.resolveRoot(projectId: projectId, snapshot: snapshot) {
        case .failure(let err):
            return .fail(err.code, err.errorDescription)
        case .success(let root):
            switch ProjectPathResolver.resolveFile(root: root, relPath: relPath) {
            case .failure(let err):
                return .fail(err.code, err.errorDescription)
            case .success(let file):
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDir) else {
                    return .fail("not_found", "missing")
                }
                if isDir.boolValue {
                    return .fail("not_found", "is a directory")
                }
                let name = file.lastPathComponent
                if isSensitive(name: name) {
                    return .fail("sensitive_blocked", "sensitive file blocked")
                }
                // Block reading inside .git objects via relative path.
                let rootPath = root.path
                let rel = String(file.path.dropFirst(rootPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if rel == ".git" || rel.hasPrefix(".git/") {
                    return .fail("sensitive_blocked", ".git is not readable")
                }

                let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
                let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
                if size > cap {
                    return .ok([
                        "relPath": relPath,
                        "kind": "too_large",
                        "language": language(for: name),
                        "truncated": true,
                        "size": size,
                        "content": "",
                    ])
                }

                guard let data = try? Data(contentsOf: file) else {
                    return .fail("failed", "cannot read file")
                }
                let lang = language(for: name)
                // Known text / markdown: never treat as binary (UTF-8 CJK used to trip the old heuristic).
                let forceText = isKnownTextExtension(name) || lang == "markdown"
                if !forceText, looksBinary(data) {
                    return .ok([
                        "relPath": relPath,
                        "kind": "binary",
                        "language": "binary",
                        "truncated": false,
                        "size": size,
                        "content": "",
                    ])
                }

                var truncated = false
                var slice = data
                if slice.count > cap {
                    slice = Data(slice.prefix(cap))
                    truncated = true
                }
                // Prefer real UTF-8; fall back to lossy decode so preview still works.
                let content = String(data: slice, encoding: .utf8)
                    ?? String(decoding: slice, as: UTF8.self)
                let kind = (lang == "markdown") ? "markdown" : "text"
                return .ok([
                    "relPath": relPath,
                    "kind": kind,
                    "language": lang,
                    "truncated": truncated,
                    "size": size,
                    "content": content,
                ])
            }
        }
    }

    private static func isSensitive(name: String) -> Bool {
        let lower = name.lowercased()
        if sensitiveNameMatchers.contains(where: { lower == $0 || lower.hasPrefix($0 + ".") }) {
            return true
        }
        if lower.hasPrefix(".env") { return true }
        if sensitiveSuffixes.contains(where: { lower.hasSuffix($0) }) { return true }
        if lower.hasPrefix("id_rsa") || lower.hasPrefix("id_ed25519") || lower.hasPrefix("id_ecdsa") {
            return true
        }
        return false
    }

    /// Extensions we always open as text (skip binary heuristic).
    private static let knownTextExtensions: Set<String> = [
        "md", "markdown", "txt", "text", "rst", "adoc",
        "swift", "kt", "kts", "java", "c", "h", "cpp", "cc", "hpp", "m", "mm",
        "js", "mjs", "cjs", "jsx", "ts", "tsx", "vue", "svelte",
        "json", "jsonc", "json5", "toml", "yml", "yaml", "xml", "plist",
        "py", "rb", "go", "rs", "php", "cs", "fs", "scala",
        "css", "scss", "less", "sass", "html", "htm", "svg",
        "sh", "bash", "zsh", "fish", "ps1", "bat", "cmd",
        "sql", "graphql", "proto",
        "gradle", "properties", "ini", "cfg", "conf", "env",
        "gitignore", "gitattributes", "editorconfig", "dockerignore",
        "dockerfile", "makefile", "cmake", "r", "lua", "pl", "pm",
        "log", "csv", "tsv", "mdx",
    ]

    private static func isKnownTextExtension(_ name: String) -> Bool {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        if knownTextExtensions.contains(ext) { return true }
        // Extension-less common text names
        let base = (lower as NSString).lastPathComponent
        return ["readme", "license", "changelog", "makefile", "dockerfile", "gemfile", "procfile"]
            .contains(base)
    }

    private static func looksBinary(_ data: Data) -> Bool {
        if data.isEmpty { return false }
        // NUL byte → almost certainly binary.
        let sample = data.prefix(4096)
        if sample.contains(0) { return true }
        // Valid UTF-8 (incl. Chinese / emoji) is text.
        if String(data: Data(sample), encoding: .utf8) != nil {
            return false
        }
        // Invalid UTF-8: high ratio of C0 controls (excluding tab/LF/CR) ⇒ binary.
        let control = sample.filter { b in
            if b == 9 || b == 10 || b == 13 { return false }
            return b < 32
        }.count
        return Double(control) / Double(sample.count) > 0.30
    }

    private static func language(for name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "md", "markdown", "mdx": return "markdown"
        case "swift": return "swift"
        case "kt", "kts": return "kotlin"
        case "js", "mjs", "cjs", "jsx": return "javascript"
        case "ts", "tsx": return "typescript"
        case "json", "jsonc", "json5": return "json"
        case "py": return "python"
        case "go": return "go"
        case "rs": return "rust"
        case "java": return "java"
        case "css", "scss", "less": return "css"
        case "html", "htm": return "html"
        case "yml", "yaml": return "yaml"
        case "sh", "bash", "zsh", "fish": return "shell"
        case "sql": return "sql"
        case "txt", "text", "log": return "text"
        default: return ext.isEmpty ? "text" : ext
        }
    }
}
