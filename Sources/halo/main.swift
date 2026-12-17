import Foundation

// The halo command. `--dev` and `--data <folder>` choose the data folder of every command.
signal(SIGPIPE, SIG_IGN)  // a saved status line command that exits early must not kill halo
exit(Commands.main(Array(CommandLine.arguments.dropFirst())))
