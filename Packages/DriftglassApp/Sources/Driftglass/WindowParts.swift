import AppKit
import DriftglassCore

// Increment 11, round 1, stage A: the parts that left the main window. «Получение обоев» is a
// sheet under «Файл» (the console path stays as the fallback), and what the window used to say
// about the agent is in «Настройки»: «Общее» (start at login, the wallpapers' own program, the
// Steam row) and «О приложении» (version, what this program is, diagnostics, removal).

/// «Получение обоев»: the panel of before in a sheet, with the line about the Steam folders and
/// «Импортировать из Steam» above it.
@MainActor
final class ContentSheetController: NSObject {
    static let size = NSSize(width: 1040, height: 700)

    let window: NSWindow
    let doneButton = NSButton(title: Text.buttonDone, target: nil, action: nil)
    let noteLabel = NSTextField(wrappingLabelWithString: Text.contentSheetNote)
    /// True from «show» to «Готово».
    var isOpen = false
    var onDone: (() -> Void)?

    init(panel: ContentPanel, steamLabel: NSTextField, steamImportButton: NSButton) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        super.init()
        window.title = Text.contentSheetTitle
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 820, height: 480)
        let content = BackgroundView(frame: NSRect(origin: .zero, size: Self.size))
        noteLabel.font = NSFont.systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.preferredMaxLayoutWidth = Self.size.width - 40
        steamLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        steamLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        steamImportButton.setContentHuggingPriority(.required, for: .horizontal)
        let steamRow = NSStackView(views: [steamLabel, steamImportButton])
        steamRow.orientation = .horizontal
        steamRow.spacing = 10
        doneButton.keyEquivalent = "\r"
        doneButton.target = self
        doneButton.action = #selector(donePressed(_:))
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, doneButton])
        buttons.orientation = .horizontal
        for view in [noteLabel, steamRow, panel, buttons] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            noteLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            noteLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            noteLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            steamRow.topAnchor.constraint(equalTo: noteLabel.bottomAnchor, constant: 8),
            steamRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            steamRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            panel.topAnchor.constraint(equalTo: steamRow.bottomAnchor, constant: 8),
            panel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            panel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            panel.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        window.contentView = content
    }

    @objc private func donePressed(_ sender: Any?) { onDone?() }
}

/// The answer to the age question: a birth date.
struct BirthDate: Equatable {
    var year: Int
    var month: Int
    var day: Int
}
