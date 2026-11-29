import AppKit
import SwiftUI

/// A small Inkwell button at the bottom-right corner of the field being typed in: a way to rewrite, translate or open
/// the editor without knowing a shortcut. Off by default, because it sits on top of another app's content.
@MainActor
final class FieldButtonController {
    static let shared = FieldButtonController()
    private let panel = FloatingPanel()
    private var shownFor: CGRect = .null

    private init() {
        panel.hasShadow = false
        panel.host(FieldButtonView())
    }

    /// Where the button goes for a field frame (Cocoa coordinates): inside its bottom-right corner. Nil for fields too
    /// small to hold it without covering the text.
    static func origin(for field: CGRect, size: CGFloat = 26) -> CGPoint? {
        guard field.width >= 160, field.height >= 34 else { return nil }
        return CGPoint(x: field.maxX - size - 6, y: field.minY + 5)
    }

    /// Shows the button for the focused field (`frame` in Cocoa screen coordinates), or hides it.
    func update(field frame: CGRect?, bundleID: String?) {
        let s = AppSettings.shared
        guard s.fieldButton, let frame, !s.noFieldButtonApps.contains(bundleID ?? ""), let origin = Self.origin(for: frame) else { return hide() }
        if frame != shownFor || !panel.isVisible {
            shownFor = frame
            panel.fit(keepTop: false)
            panel.setFrameOrigin(origin)
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    func hide() {
        guard panel.isVisible else { return }
        shownFor = .null
        panel.orderOut(nil)
    }
}

struct FieldButtonView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Menu {
            Button { ChatController.shared.open() } label: { Label("Improve or rewrite…", systemImage: "sparkles") }
            Menu {
                let main = settings.language
                Button(main.name) { translate(to: main.name) }
                Divider()
                ForEach(WritingLanguage.all.filter { $0 != main }) { lang in Button(lang.name) { translate(to: lang.name) } }
            } label: { Label("Translate", systemImage: "globe") }
            Button { EditorController.shared.open() } label: { Label("Open the editor", systemImage: "square.and.pencil") }
            Divider()
            Button("Pause Inkwell for 1 hour") { settings.pause(for: 3600) }
            Button("Hide this button in \(Coordinator.shared.frontApp?.localizedName ?? "this app")") {
                if let id = Coordinator.shared.frontApp?.bundleIdentifier { settings.noFieldButtonApps.insert(id) }
                FieldButtonController.shared.hide()
            }
        } label: {
            BrandGlyph(size: 14).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Theme.accent.gradient, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Inkwell")
        .accessibilityLabel("Inkwell actions")
    }

    /// Opens the Improve panel on the selection and asks for the translation straight away.
    private func translate(to language: String) {
        ChatController.shared.open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let model = ChatController.shared.model
            if !model.source.isEmpty, model.turns.isEmpty { model.send(QuickAction.translate(to: language)) }
        }
    }
}
