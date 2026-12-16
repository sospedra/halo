import Foundation

// The halo command. `--dev` and `--data <folder>` choose the data folder of every command.
exit(Commands.main(Array(CommandLine.arguments.dropFirst())))
