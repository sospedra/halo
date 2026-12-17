import AppKit
import HaloUI

/// `--icon <folder>`: writes the files of the app icon into the folder, as an iconset, and exits.
/// `scripts/bundle-app` runs it and hands the folder to `iconutil`. It runs before the app starts,
/// so it opens no window and no port, and reads no data of Halo or of Claude Code.
@MainActor enum IconFiles {
    enum Failure: Error {
        case noPicture(String)
    }

    static func writeIfAsked(_ options: LaunchOptions) {
        guard let folder = options.icon else { return }
        do {
            try write(to: folder)
            exit(EXIT_SUCCESS)
        } catch {
            Console.error("Halo could not write the icon into \(folder.path): \(error)")
            exit(EXIT_FAILURE)
        }
    }

    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in AppIcon.files {
            guard let image = HaloMark.icon(pixels: file.pixels),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw Failure.noPicture(file.name) }
            try data.write(to: folder.appending(path: file.name))
        }
    }
}
