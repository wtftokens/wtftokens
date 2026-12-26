// Offline release check using only the public key embedded in the app.
// Sparkle independently enforces its signed-feed policy in the running app.
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let args = CommandLine.arguments
guard args.count == 5, let rawKey = Data(base64Encoded: args[1]),
      let archiveSignature = Data(base64Encoded: args[4]) else { fail("Invalid release metadata") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
func verify(_ bytes: Data, signature: Data, label: String) {
    guard !bytes.isEmpty, key.isValidSignature(signature, for: bytes) else {
        fail("Invalid signature for " + label)
    }
    var changed = bytes
    changed[changed.startIndex] ^= 1
    guard !key.isValidSignature(signature, for: changed) else { fail("Accepted modified " + label) }
    print("Verified " + label + " and rejected modified bytes")
}

let feed = try Data(contentsOf: URL(fileURLWithPath: args[2]))
let marker = Data("<!-- sparkle-signatures:\n".utf8)
guard let split = feed.range(of: marker, options: .backwards),
      let trailer = String(data: feed[split.upperBound...], encoding: .utf8) else {
    fail("Missing signed feed footer")
}
let lines = trailer.components(separatedBy: "\n")
guard lines.count == 4, lines[0].hasPrefix("edSignature: "),
      let signature = Data(base64Encoded: String(lines[0].dropFirst("edSignature: ".count))),
      lines[1] == "length: \(split.lowerBound)", lines[2] == "-->", lines[3].isEmpty else {
    fail("Invalid signed feed footer")
}
verify(feed.prefix(split.lowerBound), signature: signature, label: "feed")
try verify(Data(contentsOf: URL(fileURLWithPath: args[3])), signature: archiveSignature, label: "archive")
