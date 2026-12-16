import Foundation

/// One AppleScript. Its text is fixed. Values reach it only as arguments of its run handler.
public struct AppleScript: Sendable, Hashable {
    public let name: String
    public let source: String
}

/// Every AppleScript Halo runs, in one place. Each finds a tab by the TTY it shows.
public enum AppleScripts {
    /// Argument: a bundle identifier. Prints true or false, and never launches the app.
    public static let isRunning = AppleScript(name: "is-running", source: """
        on run argv
        	return application id (item 1 of argv) is running
        end run
        """)

    // MARK: - Terminal

    /// Argument: a TTY. Prints "<window id>/<tab number>", or nothing.
    public static let terminalLocate = AppleScript(name: "terminal-locate", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.apple.Terminal"
        		repeat with w in windows
        			set n to 0
        			repeat with t in tabs of w
        				set n to n + 1
        				if tty of t is wanted then return ((id of w) as text) & "/" & (n as text)
        			end repeat
        		end repeat
        	end tell
        	return ""
        end run
        """)

    /// Argument: a TTY. Selects the tab, raises its window and activates Terminal. Prints true or false.
    public static let terminalFocus = AppleScript(name: "terminal-focus", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.apple.Terminal"
        		repeat with w in windows
        			repeat with t in tabs of w
        				if tty of t is wanted then
        					set selected tab of w to t
        					set index of w to 1
        					activate
        					return "true"
        				end if
        			end repeat
        		end repeat
        	end tell
        	return "false"
        end run
        """)

    /// Arguments: a TTY and a text. Runs the text in the tab, as a typed line. Prints true or false.
    public static let terminalType = AppleScript(name: "terminal-type", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.apple.Terminal"
        		repeat with w in windows
        			repeat with t in tabs of w
        				if tty of t is wanted then
        					do script (item 2 of argv) in t
        					return "true"
        				end if
        			end repeat
        		end repeat
        	end tell
        	return "false"
        end run
        """)

    // MARK: - iTerm2

    /// Argument: a TTY. Prints the session's unique id, or nothing.
    public static let iTermLocate = AppleScript(name: "iterm2-locate", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.googlecode.iterm2"
        		repeat with w in windows
        			repeat with t in tabs of w
        				repeat with s in sessions of t
        					if tty of s is wanted then return id of s
        				end repeat
        			end repeat
        		end repeat
        	end tell
        	return ""
        end run
        """)

    /// Argument: a TTY. Selects the window, tab and session, and activates iTerm2. Prints true or false.
    public static let iTermFocus = AppleScript(name: "iterm2-focus", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.googlecode.iterm2"
        		repeat with w in windows
        			repeat with t in tabs of w
        				repeat with s in sessions of t
        					if tty of s is wanted then
        						select w
        						select t
        						select s
        						activate
        						return "true"
        					end if
        				end repeat
        			end repeat
        		end repeat
        	end tell
        	return "false"
        end run
        """)

    /// Arguments: a TTY and a text. Writes the text to the session, with a newline. Prints true or false.
    public static let iTermType = AppleScript(name: "iterm2-type", source: """
        on run argv
        	set wanted to item 1 of argv
        	tell application id "com.googlecode.iterm2"
        		repeat with w in windows
        			repeat with t in tabs of w
        				repeat with s in sessions of t
        					if tty of s is wanted then
        						tell s to write text (item 2 of argv)
        						return "true"
        					end if
        				end repeat
        			end repeat
        		end repeat
        	end tell
        	return "false"
        end run
        """)
}
