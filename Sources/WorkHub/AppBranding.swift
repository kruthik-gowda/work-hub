import AppKit

@MainActor
enum WorkHubBranding {
    static var appIcon: NSImage? {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// NSAlert can retain Launch Services' generic icon after a local rebuild.
/// Use the bundle resource directly so dialogs match this exact app package.
@MainActor
func makeWorkHubAlert() -> NSAlert {
    let alert = NSAlert()
    if let icon = WorkHubBranding.appIcon { alert.icon = icon }
    return alert
}
