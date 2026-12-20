import Foundation

/// Pure string formatters shared by the menu bar and smoke tests.
public enum MenuBarFormatting {
    public static func historyMenuTitle(
        source: String,
        result: String,
        sourceLimit: Int = 22,
        resultLimit: Int = 20
    ) -> String {
        let flatSource = flatten(source, limit: sourceLimit)
        let flatResult = flatten(result, limit: resultLimit)
        guard !flatResult.isEmpty else { return flatSource }
        return "\(flatSource) → \(flatResult)"
    }

    public static func providerLabel(name: String, model: String, untitled: String) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? untitled : trimmedName
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedModel.isEmpty ? resolvedName : "\(resolvedName) (\(trimmedModel))"
    }

    private static func flatten(_ text: String, limit: Int) -> String {
        let flattened = MarkdownLinkUtils.stripMarkdownLinks(in: text)
            .split(whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return flattened.count > limit ? String(flattened.prefix(limit)) + "…" : flattened
    }
}
