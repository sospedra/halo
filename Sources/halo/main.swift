import Foundation
import HaloKit

// The halo command. WP-2F owns every command but `statusline`, which WP-2E owns in Statusline.swift.
let arguments = Array(CommandLine.arguments.dropFirst())
let status: Int32 = switch arguments.first {
case "statusline": Statusline.run(Array(arguments.dropFirst()))
default: Commands.run(arguments)
}
exit(status)
