// Checks a signed update zip against the public key built into the app, so a release signed with the
// wrong key fails in CI instead of being rejected by every installed copy.
// usage: swift scripts/verify-update.swift <Info.plist> <zip> <sign_update output file>
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 4 else { fail("usage: verify-update.swift <Info.plist> <zip> <signature file>") }
guard let plist = NSDictionary(contentsOfFile: args[1]),
      let keyText = plist["SUPublicEDKey"] as? String, let keyData = Data(base64Encoded: keyText),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
else { fail("no valid SUPublicEDKey in \(args[1])") }
guard let zip = FileManager.default.contents(atPath: args[2]) else { fail("can't read \(args[2])") }
guard let text = try? String(contentsOfFile: args[3], encoding: .utf8),
      let match = text.firstMatch(of: #/sparkle:edSignature="([^"]+)"/#),
      let signature = Data(base64Encoded: String(match.1))
else { fail("no signature in \(args[3])") }
guard key.isValidSignature(signature, for: zip) else {
    fail("the update's signature doesn't match the app's SUPublicEDKey. Check the SPARKLE_PRIVATE_KEY secret.")
}
print("Signature matches the app's public key")
