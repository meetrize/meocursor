import Foundation

enum ProjectPathResolveError: LocalizedError {
    case unresolved
    case escape
    case notFound

    var errorDescription: String? {
        switch self {
        case .unresolved: return "path_unresolved"
        case .escape: return "path_escape"
        case .notFound: return "not_found"
        }
    }

    var code: String { errorDescription ?? "failed" }
}

enum ProjectPathResolver {
    /// Resolve a projectId (open label or absolute historical path) to a real directory.
    static func resolveRoot(projectId: String, snapshot: PortalSnapshot) -> Result<URL, ProjectPathResolveError> {
        let raw = projectId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .failure(.unresolved) }

        if raw.hasPrefix("/") {
            return validatedDirectory(URL(fileURLWithPath: raw))
        }

        // Prefer historical absolute path with matching label.
        if let hist = snapshot.historicalProjects.first(where: {
            $0.label.caseInsensitiveCompare(raw) == .orderedSame || $0.id == raw
        }) {
            return validatedDirectory(URL(fileURLWithPath: hist.path))
        }

        // Cursor recent folders (includes currently open workspaces).
        for path in RecentProjectsReader.allRecentFolderPaths() {
            let url = URL(fileURLWithPath: path)
            if url.lastPathComponent.caseInsensitiveCompare(raw) == .orderedSame {
                if case .success(let ok) = validatedDirectory(url) { return .success(ok) }
            }
        }

        // Common local roots.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Projects/\(raw)"),
            home.appendingPathComponent("Developer/\(raw)"),
            home.appendingPathComponent("Documents/\(raw)"),
            URL(fileURLWithPath: "/Users/meetrice/Projects/\(raw)"),
        ]
        for url in candidates {
            if case .success(let ok) = validatedDirectory(url) { return .success(ok) }
        }

        return .failure(.unresolved)
    }

    /// Join `relPath` under project root with jail + symlink resolution.
    static func resolveFile(root: URL, relPath: String) -> Result<URL, ProjectPathResolveError> {
        let trimmed = relPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .success(root) }

        let parts = trimmed.split(separator: "/").map(String.init)
        guard !parts.contains(".."), !parts.contains("") else {
            return .failure(.escape)
        }

        var url = root
        for part in parts {
            url.appendPathComponent(part)
        }

        let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL.path
        let absResolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = rootResolved.hasSuffix("/") ? rootResolved : rootResolved + "/"
        guard absResolved == rootResolved || absResolved.hasPrefix(rootPrefix) else {
            return .failure(.escape)
        }
        guard FileManager.default.fileExists(atPath: absResolved) else {
            return .failure(.notFound)
        }
        return .success(URL(fileURLWithPath: absResolved))
    }

    static func validatedDirectory(_ url: URL) -> Result<URL, ProjectPathResolveError> {
        var isDir: ObjCBool = false
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return .failure(.notFound)
        }
        return .success(URL(fileURLWithPath: path))
    }
}
