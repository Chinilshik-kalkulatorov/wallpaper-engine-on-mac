import Foundation
import LibraryKit

/// The state of the sheet «Удалить Driftglass» (increment 8).
public struct UninstallState: Sendable, Equatable {
    /// What was measured when the sheet opened; nil while it is being measured.
    public var survey: UninstallSurvey?
    public var measuring = false
    /// «Удалить и библиотеку»: off by default, and off again every time the sheet opens.
    public var includeLibrary = false
    public var working = false
    /// The last removal, when one ran.
    public var report: UninstallReport?

    public init() {}
}

/// What the sheet draws: the lines of what goes and what stays, and whether «Удалить…» may be
/// pressed (and why not).
public struct UninstallView: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        public let text: String
        /// A detail under the line (smaller, grey).
        public let detail: String?

        public init(_ text: String, detail: String? = nil) {
            self.text = text
            self.detail = detail
        }
    }

    public var goes: [Line] = []
    public var stays: [Line] = []
    /// The switch for the library: its title with the size; nil when there is no library.
    public var librarySwitch: String?
    public var includeLibrary = false
    /// A state line: measuring, working, why nothing can be removed, or what failed.
    public var state: String?
    public var stateIsError = false
    public var canRemove = false

    /// Draws the state of the model.
    public static func make(_ state: UninstallState, available: Bool, fileWork: Bool) -> UninstallView {
        var view = UninstallView()
        view.includeLibrary = state.includeLibrary
        guard available else {
            view.state = Text.uninstallUnavailable
            view.stateIsError = true
            return view
        }
        guard let survey = state.survey, !state.measuring else {
            view.state = Text.uninstallMeasuring
            return view
        }
        func mask(_ url: URL) -> String { LaunchFactsCollector.mask(url.path, identity: .current) }
        // What goes. 1.1.1: the keeper's service first.
        if survey.serviceManaged {
            view.goes.append(Line(Text.uninstallServiceLine(survey.service?.label ?? SteamRowService.realLabel, loaded: survey.service?.loaded)))
        }
        view.goes.append(Line(survey.jobLoaded ? Text.uninstallAgentLine(survey.jobLabel) : Text.uninstallAgentNotLoaded(survey.jobLabel)))
        view.goes.append(Line(Text.uninstallJobFilesLine(mask(survey.jobDirectory), Text.bytes(survey.bytes(.jobFiles)))))
        if let copy = survey.loginCopy {
            view.goes.append(Line(Text.uninstallLoginCopyLine(mask(copy), Text.bytes(survey.loginCopyBytes))))
        }
        let parts = UninstallCategory.shownOrder.compactMap { category -> String? in
            let entries = survey.entries(category)
            guard !entries.isEmpty else { return nil }
            return Text.uninstallCategoryPart(category, Text.bytes(survey.bytes(category)), entries.map(\.name))
        }
        view.goes.append(Line(Text.uninstallRuntimeLine(mask(survey.supportDirectory), Text.bytes(survey.runtimeBytes)),
                              detail: parts.isEmpty ? Text.uninstallRuntimeNothing : parts.joined(separator: "\n")))
        if survey.webStores > 0 { view.goes.append(Line(Text.uninstallWebStoresLine(survey.webStores))) }
        // Increment 11: the button of the Steam row, and that Steam must not run meanwhile.
        if survey.rowGoes { view.goes.append(Line(Text.uninstallRowLine(steamRunning: survey.row?.steamRunning ?? false))) }
        if let application = survey.application {
            view.goes.append(Line(Text.uninstallApplicationLine(mask(application), Text.bytes(survey.applicationBytes))))
        } else if let problem = survey.applicationProblem, survey.problem == nil {
            view.goes.append(Line(Text.uninstallNoApplicationLine(problem)))
        }
        if survey.hasLibrary {
            view.librarySwitch = Text.uninstallLibrarySwitch(Text.bytes(survey.bytes(.library)))
            if state.includeLibrary {
                view.goes.append(Line(Text.uninstallLibraryGoes(mask(survey.libraryRoot), Text.bytes(survey.bytes(.library)),
                                                                folderGoes: survey.folderGoes(includeLibrary: true))))
            }
        }
        // What stays.
        if survey.hasLibrary, !state.includeLibrary {
            view.stays.append(Line(Text.uninstallLibraryStays(mask(survey.libraryRoot), Text.bytes(survey.bytes(.library)))))
        }
        let foreign = survey.foreignEntries
        if !foreign.isEmpty {
            view.stays.append(Line(Text.uninstallForeignStays(mask(survey.supportDirectory), foreign.count),
                                   detail: Text.uninstallNames(foreign.map(\.name))))
        }
        view.stays.append(Line(Text.uninstallStaysSteam))
        view.stays.append(Line(Text.uninstallStaysPermission))
        view.stays.append(Line(Text.uninstallStaysShortcut))
        if !survey.outside.isEmpty {
            view.stays.append(Line(Text.uninstallOutsideStays,
                                   detail: survey.outside.map { Text.uninstallOutsideLine(mask($0.path), Text.bytes($0.bytes)) }.joined(separator: "\n")))
        }
        // Whether it may start.
        if let problem = survey.problem {
            view.state = problem
            view.stateIsError = true
        } else if state.working {
            view.state = Text.uninstallWorking
        } else if let report = state.report, report.completed {
            view.state = ([Text.uninstallDone] + report.lines).joined(separator: "\n")
        } else if fileWork {
            view.state = Text.uninstallBusyFiles
            view.stateIsError = true
        } else if let report = state.report, let failure = report.failure {
            view.state = ([failure] + report.lines).joined(separator: "\n")
            view.stateIsError = true
            view.canRemove = true
        } else {
            view.canRemove = true
        }
        return view
    }
}

extension AppModel {
    public var uninstallView: UninstallView {
        UninstallView.make(uninstall, available: uninstallTarget != nil, fileWork: fileWorkRunning)
    }

    /// The question asked before anything goes: it names what will be deleted.
    public var uninstallConfirmation: (title: String, text: String, button: String)? {
        guard let survey = uninstall.survey else { return nil }
        return (Text.confirmUninstallTitle, Text.confirmUninstallText(survey.confirmationParts(includeLibrary: uninstall.includeLibrary)),
                Text.confirmUninstallButton)
    }

    /// Measures again; the switch for the library goes back to off when the sheet opens.
    func surveyUninstall() async {
        guard let target = uninstallTarget, !uninstall.working else { return }
        uninstallSurveyGeneration += 1
        let generation = uninstallSurveyGeneration
        uninstall.measuring = true
        uninstall.includeLibrary = false
        uninstall.report = nil
        changed()
        let survey = await Task.detached { UninstallSurvey.make(target) }.value
        guard generation == uninstallSurveyGeneration else { return }
        uninstall.survey = survey
        uninstall.measuring = false
        changed()
    }

    func setUninstallLibrary(_ on: Bool) {
        guard !uninstall.working else { return }
        uninstall.includeLibrary = on
        changed()
    }

    /// Carries the removal out. While it works on the application's own folder, no action and no
    /// regular look writes into that folder; on success the application quits (`onUninstalled`),
    /// otherwise it stays open with what was done and what stopped it.
    func runUninstall() async {
        guard let target = uninstallTarget else {
            fail(Text.uninstallUnavailable)
            return
        }
        guard !uninstall.working, let survey = uninstall.survey, survey.problem == nil else { return }
        guard !fileWorkRunning else {
            fail(Text.uninstallBusyFiles)
            return
        }
        let own = target.paths.supportDirectory.standardizedFileURL.path == paths.supportDirectory.standardizedFileURL.path
        uninstall.working = true
        uninstall.report = nil
        busyCount += 1
        if own { frozenForRemoval = true }
        say(Text.uninstallWorking)
        let report = await Uninstaller.perform(target, includeLibrary: uninstall.includeLibrary && survey.hasLibrary)
        busyCount -= 1
        uninstall.working = false
        uninstall.report = report
        // A quit asked for during the removal was held back (`answerQuit`); it goes on now.
        let quitWanted = quitHeldForRemoval
        quitHeldForRemoval = false
        if report.completed {
            say(([Text.uninstallDone] + report.lines).joined(separator: " "))
            // The application quits here in any case.
            onUninstalled?(report)
        } else {
            frozenForRemoval = false
            fail(([report.failure ?? Text.uninstallUnavailable] + report.lines).joined(separator: " "))
            if !quitWanted {
                await refresh(includeJob: true)
                // What is left now is what the sheet shows.
                let survey = await Task.detached { UninstallSurvey.make(target) }.value
                uninstall.survey = survey
            }
        }
        changed()
        if quitWanted, !report.completed { onQuitReady?() }
    }
}
