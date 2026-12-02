import Foundation
import CryptoKit

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    if arguments.count == 2, arguments[0] == "generate-test-key" {
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = Curve25519.Signing.PrivateKey()
        let privateURL = directory.appendingPathComponent("private-key.txt")
        try key.rawRepresentation.base64EncodedData().write(to: privateURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: privateURL.path)
        try key.publicKey.rawRepresentation.base64EncodedData().write(to: directory.appendingPathComponent("public-key.txt"))
    } else if arguments.count == 4, arguments[0] == "verify" {
        let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        guard let signature = Data(base64Encoded: arguments[2]), let keyData = Data(base64Encoded: arguments[3]) else { throw CocoaError(.fileReadCorruptFile) }
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        guard key.isValidSignature(signature, for: archive) else { throw CocoaError(.fileReadCorruptFile) }
        print("EdDSA signature verified")
    } else {
        throw CocoaError(.fileReadInvalidFileName)
    }
} catch {
    FileHandle.standardError.write(Data("Update key/signature validation failed\n".utf8))
    exit(1)
}
