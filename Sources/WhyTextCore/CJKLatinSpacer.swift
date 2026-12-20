import Foundation

public enum CJKLatinSpacer {
    public static func apply(toPlainText text: String) -> String {
        guard !text.isEmpty else { return text }

        var output = ""
        output.reserveCapacity(text.count)

        var previous: Character?
        var isInlineCode = false
        var isFencedCode = false
        var lineBacktickCount = 0
        var linkDestinationDepth = 0
        var isAngleAutolink = false
        var isBareURL = false

        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]

            if character == "\n" {
                previous = nil
                lineBacktickCount = 0
                linkDestinationDepth = 0
                isAngleAutolink = false
                isBareURL = false
                output.append(character)
                index = text.index(after: index)
                continue
            }

            if character == "`" {
                lineBacktickCount += 1
                if lineBacktickCount >= 3 {
                    isFencedCode.toggle()
                    isInlineCode = false
                } else if !isFencedCode {
                    isInlineCode.toggle()
                }
                output.append(character)
                previous = character
                index = text.index(after: index)
                continue
            }

            if !isInlineCode && !isFencedCode {
                // Skip Markdown link destinations `](...)` (supporting balanced parens in URLs).
                if linkDestinationDepth > 0 {
                    if character == "(" {
                        linkDestinationDepth += 1
                    } else if character == ")" {
                        linkDestinationDepth -= 1
                    } else if character.isWhitespace {
                        linkDestinationDepth = 0
                    }
                    output.append(character)
                    previous = character
                    index = text.index(after: index)
                    continue
                }

                if previous == "]", character == "(" {
                    linkDestinationDepth = 1
                    output.append(character)
                    previous = character
                    index = text.index(after: index)
                    continue
                }

                // Skip angle-bracket autolinks `<https://...>`, `<http://...>`, `<mailto:...>`.
                if isAngleAutolink {
                    if character == ">" || character.isWhitespace {
                        isAngleAutolink = false
                    }
                    output.append(character)
                    previous = character
                    index = text.index(after: index)
                    continue
                }

                if character == "<", hasAutolinkPrefix(in: text, at: text.index(after: index)) {
                    isAngleAutolink = true
                    output.append(character)
                    previous = character
                    index = text.index(after: index)
                    continue
                }

                // Skip bare `http://` / `https://` URLs.
                if isBareURL {
                    if isBareURLTerminator(character) {
                        isBareURL = false
                    } else {
                        output.append(character)
                        previous = character
                        index = text.index(after: index)
                        continue
                    }
                } else if hasHTTPPrefix(in: text, at: index) {
                    isBareURL = true
                    if let previous,
                       !previous.isWhitespace,
                       needsSpaceBetween(previous, character) {
                        output.append(" ")
                    }
                    output.append(character)
                    previous = character
                    index = text.index(after: index)
                    continue
                }
            }

            if !isInlineCode,
               !isFencedCode,
               let previous,
               !previous.isWhitespace,
               !character.isWhitespace,
               needsSpaceBetween(previous, character) {
                output.append(" ")
            }

            output.append(character)
            previous = character
            index = text.index(after: index)
        }

        return output
    }

    private static func hasHTTPPrefix(in text: String, at index: String.Index) -> Bool {
        let rest = text[index...]
        return rest.hasPrefix("https://") || rest.hasPrefix("http://")
    }

    private static func hasAutolinkPrefix(in text: String, at index: String.Index) -> Bool {
        guard index < text.endIndex else { return false }
        let rest = text[index...]
        return rest.hasPrefix("https://") || rest.hasPrefix("http://") || rest.hasPrefix("mailto:")
    }

    private static func isBareURLTerminator(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        switch character {
        case ")", "]", ">", "\"", "'", "。", "，", "、", "；", "：", "！", "？", "）", "】", "》", "」", "』":
            return true
        default:
            return false
        }
    }

    public static func needsSpaceBetween(_ lhs: Character, _ rhs: Character) -> Bool {
        (isCJK(lhs) && isLatinOrNumber(rhs)) || (isLatinOrNumber(lhs) && isCJK(rhs))
    }

    private static func isLatinOrNumber(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            CharacterSet.alphanumerics.contains(scalar) && !isCJK(scalar)
        }
    }

    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains(where: isCJK)
    }

    private static func isCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF,
             0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xAC00...0xD7AF,
             0xF900...0xFAFF:
            return true
        default:
            return false
        }
    }
}
