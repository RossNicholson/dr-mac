import AppKit
import Observation
import SwiftUI

/// The menu bar item: a stethoscope (with scan progress or a warning next to
/// it) and the shared menu bar panel that drops down from it
@MainActor
final class StatusBarController {
    private let state: AppState
    private let statusItem: NSStatusItem
    private let panel: MenuBarPanelController

    init(state: AppState) {
        self.state = state
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading

        let panel = MenuBarPanelController(statusItem: statusItem)
        self.panel = panel
        panel.setContent {
            MenuBarPanel(close: { [weak panel] in panel?.close() }).environment(state)
        }
        panel.onOpen = { [state] in
            state.refreshPermissions()
            state.definitions.refresh()
        }
        observe()
    }

    func remove() {
        panel.close()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    /// Re-renders whenever the scan, the definitions or the health change
    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.observe()
                self?.panel.fitToContent()
            }
        }
    }

    private func update() {
        guard let button = statusItem.button else { return }
        let health = state.health
        let symbol = switch health {
        case .threats: "cross.case.fill"
        default: "stethoscope"
        }
        let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: "Dr. Mac")
        icon?.isTemplate = true
        button.image = icon

        if state.scan.isRunning {
            let text = state.scan.fraction.map { " \(Int(($0 * 100).rounded(.down)))%" } ?? " Scanning…"
            button.attributedTitle = NSAttributedString(string: text)
            button.toolTip = "Dr. Mac is running a \(state.scan.runningKind?.title.lowercased() ?? "scan")"
        } else if case .threats(let n) = health {
            button.attributedTitle = NSAttributedString(string: " \(n)", attributes: [.foregroundColor: NSColor.systemOrange])
            button.toolTip = "Dr. Mac found \(n == 1 ? "a threat" : "\(n) threats") that need you"
        } else if health == .outdated {
            button.attributedTitle = NSAttributedString(string: " !", attributes: [.foregroundColor: NSColor.systemOrange])
            button.toolTip = "Dr. Mac's virus definitions are out of date"
        } else {
            button.title = ""
            button.toolTip = state.protection.isWatching ? "Dr. Mac is watching for new threats" : "Dr. Mac"
        }
    }
}
