// Spike 83a: stands in for the app. Writes widget.json to the App Group and reloads timelines.
import Foundation
import WidgetKit
let group = CommandLine.arguments[1]
guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
    print("✗ no container for \(group)"); exit(1)
}
let text = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "hello \(Date())"
try! Data(text.utf8).write(to: dir.appendingPathComponent("widget.json"))
if #available(macOS 11, *) { WidgetCenter.shared.reloadAllTimelines() }
print("✓ wrote \(dir.path)/widget.json")
