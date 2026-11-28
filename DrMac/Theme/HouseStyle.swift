// The shared look (colours, fonts, buttons, cards, the menu bar panel and the
// updater) lives in the HouseStyle package, shared with Ross's other Mac apps.
// Re-exported so every file here can use it without its own import.
@_exported import HouseStyle

extension AppInfo {
    static let drMac = AppInfo(name: "Dr. Mac", repo: "dr-mac", cask: "drmac",
                               coffeeLine: "If Dr. Mac keeps your Mac healthy")
}
