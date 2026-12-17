import AppKit
import HaloKit
import HaloUI

/// The questions the app asks in an alert: the quit dialog (round 1, item 5), and the confirm of End session…
/// and Stop all sessions. HaloUI holds their words and what each answer does.
@MainActor enum QuitDialog {
    /// What the quit does. It asks only when a person quits a live run while a session runs and the warning is on.
    static func answer(for shell: Shell) -> QuitAnswer {
        guard asks(shell), case .ask(let question) = QuitPlan.make(shell.model.world) else { return QuitAnswer(.quit) }
        return ask(question)
    }

    /// A script, launchd, a logout or a restart gets no dialog. A replay has no session to end.
    static func asks(_ shell: Shell) -> Bool {
        !Shell.quitsUnasked && shell.options.replay == nil && !systemQuits
    }

    /// macOS names its reason on the quit event of a logout, a restart or a shutdown.
    static var systemQuits: Bool {
        NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    static func ask(_ question: QuitQuestion) -> QuitAnswer {
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.message
        for choice in QuitChoice.allCases { alert.addButton(withTitle: choice.title) }
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = QuitQuestion.box
        NSApp.activate()
        let pressed = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choice = QuitChoice.allCases.indices.contains(pressed) ? QuitChoice.allCases[pressed] : .cancel
        return QuitAnswer(choice, doNotAskAgain: isTicked(alert.suppressionButton))
    }

    /// AppKit keeps a tick box as a number.
    static func isTicked(_ box: NSButton?) -> Bool {
        box?.integerValue == NSControl.StateValue.on.rawValue
    }

    static func confirms(_ confirm: SessionConfirm) -> Bool {
        let alert = NSAlert()
        alert.messageText = confirm.title
        alert.informativeText = confirm.message
        alert.addButton(withTitle: confirm.button)
        alert.addButton(withTitle: QuitChoice.cancel.title)
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func say(_ line: String) {
        let alert = NSAlert()
        alert.messageText = line
        alert.runModal()
    }
}
