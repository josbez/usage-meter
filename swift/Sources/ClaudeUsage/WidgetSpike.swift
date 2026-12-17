// Spike 83a only: hand the menu bar text to the widget through the App Group.
// The group id comes from Info.plist (UMAppGroup, set by spike/widget/bundle.sh);
// without it (a build without the extension) this does nothing.
import Foundation
import WidgetKit

func writeWidgetSpike(_ text: String) {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "UMAppGroup") as? String,
          let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return }
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    try? Data("\(text) · \(f.string(from: Date()))".utf8).write(to: dir.appendingPathComponent("widget.json"), options: .atomic)
    WidgetCenter.shared.reloadAllTimelines()
}
