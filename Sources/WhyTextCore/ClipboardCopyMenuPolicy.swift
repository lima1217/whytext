import Foundation

/// Rules for recognizing the real Copy command in an app's menu bar before
/// pressing it through Accessibility.
public enum ClipboardCopyMenuPolicy {
    public static let editMenuTitles: Set<String> = ["Edit", "编辑", "編輯", "編集", "편집"]
    public static let copyItemTitles: Set<String> = ["Copy", "拷贝", "复制", "拷貝", "コピー", "복사"]

    /// Whether a menu item is the Copy command.
    ///
    /// Only the Edit menu may be matched by title: outside it, localized titles
    /// collide with unrelated commands. Finder's File > Duplicate is "复制" in
    /// Simplified Chinese, while its Edit > Copy is "拷贝"; matching titles
    /// everywhere once pressed Duplicate and copied the selected Desktop file.
    /// A Command-only-C key equivalent is unambiguous in any menu.
    public static func isCopyMenuItem(
        title: String?,
        commandCharacter: String?,
        commandModifiers: Int?,
        inEditMenu: Bool
    ) -> Bool {
        if let commandCharacter,
           commandCharacter.caseInsensitiveCompare("C") == .orderedSame,
           (commandModifiers ?? 0) == 0 {
            return true
        }
        return inEditMenu && title.map(copyItemTitles.contains) == true
    }
}
