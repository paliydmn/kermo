import DFMCore
import Foundation
import Testing
@testable import DFileManager

/// This checkout's root.
private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func text(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

/// Support Kermo… and About open README#support-kermo: the section must keep that heading.
@Test func theSupportSectionIsInTheReadme() throws {
    #expect(try text("README.md").contains("\n## Support Kermo\n"))
}

/// Every default shortcut of every command is on docs/shortcuts.md, as the menus write it (⌃⌥⇧⌘). A range there
/// ("⌘1…⌘4") covers the keys between; a few are written as the character typed ("⌘+" for ⇧⌘=).
@MainActor @Test func everyDefaultShortcutIsInTheDocs() throws {
    var page = try text("docs/shortcuts.md")
    let range = try NSRegularExpression(pattern: #"(\S*?)(\d)…\1(\d)"#)
    for m in range.matches(in: page, range: NSRange(page.startIndex..., in: page)) {
        let s = page as NSString, mods = s.substring(with: m.range(at: 1))
        guard let a = Int(s.substring(with: m.range(at: 2))), let b = Int(s.substring(with: m.range(at: 3))), a <= b else { continue }
        page += " " + (a...b).map { mods + "\($0)" }.joined(separator: " ")
    }
    let typed = ["⇧⌘=": "⌘+", "⇧=": "`+`"]
    var missing: [String] = []
    for c in AppDelegate().makeCommands() {
        for k in c.keys where !page.contains(k.display) && !(typed[k.display].map(page.contains) ?? false) {
            missing.append("\(c.title): \(k.display)")
        }
    }
    #expect(missing.isEmpty, "not on docs/shortcuts.md: \(missing)")
}

/// The `defaults` the app keeps by itself — window state, recents, choices made in the UI — aren't options to set by
/// hand, so docs/configuration.md leaves them out ("Leave those to the app"). A key the code reads that is in neither
/// list fails here: document it, or add it below.
private let keptByTheApp: Set<String> = [
    "aiChatShown",
    "editorMoreTools", "folderSort", "hiddenColumns", "lastMask", "listSort", "monitorSnooze", "panelPaths", "placeLastList", "panelSession", "panelTabIndex", "panelTabs", "recentFilters", "recentServers", "recentTags",
    "runOnServers", "runOnServersCommand", "searchCase", "searchHidden", "searchFrecency", "searchName", "searchRecent", "searchSpotlight",
    "searchTag", "searchText", "showHidden", "showPerms", "sidebarFolded", "sidebarVisible", "splitSize", "sshTabs", "terminalGroups", "terminalTabs", "theme", "toolsTableColumns", "toolsTableHeights", "toolsTableSort",
    "updateChecked", "updateLatest", "updateSkipped",
    "viewerLineNumbers",
]

@Test func everyOptionIsDocumented() throws {
    let page = try text("docs/configuration.md")
    let read = try NSRegularExpression(pattern: #"(?:forKey|forKey:)\s*:?\s*"([A-Za-z0-9_.]+)""#)
    var keys = Set<String>()
    let sources = root.appendingPathComponent("Sources")
    for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
        let s = try String(contentsOf: file, encoding: .utf8)
        for m in read.matches(in: s, range: NSRange(s.startIndex..., in: s)) { keys.insert((s as NSString).substring(with: m.range(at: 1))) }
    }
    #expect(keys.count > keptByTheApp.count, "the scan found the keys")
    let undocumented = keys.subtracting(keptByTheApp).filter { !page.contains("`\($0)`") }.sorted()
    #expect(undocumented.isEmpty, "read in Sources/, not on docs/configuration.md: \(undocumented)")
    #expect(keptByTheApp.subtracting(keys).isEmpty, "no longer read: \(keptByTheApp.subtracting(keys).sorted())")
}

/// Every whole tool in docs/tools.md — the recipes, the restic example — loads as Kermo reads a tool, with no problem.
@Test func theToolsInTheDocsLoad() throws {
    let page = try text("docs/tools.md")
    let tools = page.matches(of: /```json\n(\{\s*"schema": 1[\s\S]*?)```/).map { String($0.1) }
    #expect(tools.count == 6, "the smallest, four recipes, restic")
    for t in tools {
        let id = try #require(t.firstMatch(of: /"id": "([a-z0-9-]+)"/)?.1)
        let problems = ToolSchema.validate(Data(t.utf8), file: "\(id).json").problems
        #expect(problems.isEmpty, "\(id): \(problems)")
    }
}

/// Make with AI… gives the model the format as the docs tell it (task 23 PR 9): the app's copy is docs/tools.md from
/// "The fields that work now" to its end.
@Test func theToolFormatTheAIGetsIsTheDocs() throws {
    let page = try text("docs/tools.md"), from = try #require(page.range(of: "### The fields that work now\n"))
    #expect(ToolNew.format == String(page[from.lowerBound...]),
            "copy it: awk '/^### The fields that work now$/{on=1} on' docs/tools.md > Sources/DFMCore/Resources/ai/tool-format.md")
}
