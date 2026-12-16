// Checks a Sparkle EdDSA signature with the SUPublicEDKey of an app, as Sparkle does before it installs an update.
// Usage: verify-update <Halo.app> <archive> <base64 signature>
import CryptoKit
import Foundation

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("verify-update: \(message)\n".utf8))
    exit(1)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 3 else { stop("usage: verify-update <Halo.app> <archive> <base64 signature>") }

let info = NSDictionary(contentsOf: URL(filePath: arguments[0]).appending(path: "Contents/Info.plist"))
guard let publicKey = (info?["SUPublicEDKey"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
    stop("\(arguments[0]) has no SUPublicEDKey")
}
guard let signature = Data(base64Encoded: arguments[2]) else { stop("the signature is not base64") }
guard let archive = FileManager.default.contents(atPath: arguments[1]) else { stop("cannot read \(arguments[1])") }

let key: Curve25519.Signing.PublicKey
do {
    key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
} catch {
    stop("SUPublicEDKey is not an Ed25519 public key")
}
guard key.isValidSignature(signature, for: archive) else {
    stop("the signature of \(arguments[1]) does not match the SUPublicEDKey of \(arguments[0])")
}
print("The EdDSA signature matches SUPublicEDKey.")
