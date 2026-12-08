import AppKit
import DriftglassCore

/// What the settings panel asks the window for, because it needs a question, a file or the
/// clipboard first (increment 6, «Ваши пресеты»).
enum PresetRequest: Equatable {
    case save(itemID: String)
    case loadFile(itemID: String)
    case loadClipboard(itemID: String)
    case applyToAll(itemID: String)
    case delete(itemID: String, name: String)
    /// «Сбросить» of «Ваши пресеты»: asked first, with what will be lost.
    case resetAll(itemID: String)
}

extension MainWindowController {
    func presetRequest(_ request: PresetRequest) {
        switch request {
        case .save(let itemID):
            ask(TextQuestion(title: Text.presetNameQuestion, initial: model.settingsView?.title ?? "")) { [weak self] name in
                guard let self, let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                self.model.perform(.savePreset(itemID: itemID, name: name))
            }
        case .loadFile(let itemID):
            let take: @MainActor (URL?) -> Void = { [weak self] url in
                guard let self, let url else { return }
                self.loadPresetFile(url, itemID: itemID)
            }
            if let choosePresetFile {
                choosePresetFile(take)
                return
            }
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.message = Text.presetFilePanelMessage
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { take(response == .OK ? panel.url : nil) }
            }
        case .loadClipboard(let itemID):
            guard let text = clipboardReader() else {
                model.report(Text.presetDocumentNotLoaded(.clipboard, Text.clipboardHasNoText), isError: true)
                return
            }
            model.perform(.loadPresetText(itemID: itemID, text: text, source: .clipboard))
        case .applyToAll(let itemID):
            // Round 2: Wallpaper Engine's dialog with a box per shared option.
            showApplyToAll(itemID: itemID)
        case .resetAll(let itemID):
            guard let question = model.resetAllQuestion(itemID: itemID) else { return }
            ask(Confirmation(title: question.title, text: question.text, button: Text.resetAllConfirm)) { [weak self] confirmed in
                if confirmed { self?.model.perform(.resetAll(itemID: itemID)) }
            }
        case .delete(let itemID, let name):
            ask(Confirmation(title: Text.presetDeleteQuestion(name), text: Text.presetDeleteText, button: Text.presetDeleteButton)) { [weak self] confirmed in
                if confirmed { self?.model.perform(.deletePreset(itemID: itemID, name: name)) }
            }
        }
    }

    /// Reads a preset file: at most `PresetDocument.maximumBytes` and one byte more (a larger
    /// file is refused by the document's own check, without reading all of it).
    func loadPresetFile(_ url: URL, itemID: String) {
        let name = url.lastPathComponent
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            model.report(Text.presetDocumentNotLoaded(.file(name), Text.presetFileUnreadable), isError: true)
            return
        }
        defer { try? handle.close() }
        let data: Data = ((try? handle.read(upToCount: PresetDocument.maximumBytes + 1)) ?? nil) ?? Data()
        guard data.count <= PresetDocument.maximumBytes else {
            model.report(Text.presetDocumentNotLoaded(.file(name), PresetDocument.ReadError.tooLarge(bytes: data.count).text), isError: true)
            return
        }
        guard let text = String(data: data, encoding: .utf8) else {
            model.report(Text.presetDocumentNotLoaded(.file(name), Text.presetFileNotText), isError: true)
            return
        }
        model.perform(.loadPresetText(itemID: itemID, text: text, source: .file(name)))
    }
}
