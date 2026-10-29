import Foundation

enum PathSlug {
    /// `Users-meetrice-Projects-meobrowser` → `meobrowser`
    /// `Volumes-SSD4T-pro-meonote` → `meonote`
    static func displayName(fromSlug slug: String) -> String {
        let parts = slug.split(separator: "-").map(String.init)
        guard let last = parts.last, !last.isEmpty else { return slug }
        return last
    }

    /// Prefer an open workspace label that matches the slug's last segment.
    static func resolveLabel(slug: String, openLabels: Set<String>) -> String {
        let trailing = displayName(fromSlug: slug)
        if openLabels.contains(trailing) {
            return trailing
        }
        // Case-insensitive match
        if let match = openLabels.first(where: { $0.caseInsensitiveCompare(trailing) == .orderedSame }) {
            return match
        }
        return trailing
    }

    static func projectSlug(fromTranscriptFile url: URL) -> String? {
        // …/projects/<slug>/agent-transcripts/<uuid>/<uuid>.jsonl
        let parts = url.pathComponents
        guard let projectsIdx = parts.firstIndex(of: "projects") else { return nil }
        let slugIdx = projectsIdx + 1
        guard slugIdx < parts.count else { return nil }
        return parts[slugIdx]
    }

    static func sessionID(fromTranscriptFile url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }
}
