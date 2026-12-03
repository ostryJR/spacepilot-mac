// backup-signing-identity: exports ONLY the "spacepilot-mac local signing" identity (certificate + private key) from
// the login keychain to a password-protected .p12, so releases can keep the same signature if this Mac is lost.
// (`security export -t identities` would export every identity in the keychain.)
//
//   backup-signing-identity [OUT_DIR]     default: ~/Documents/spacepilot-mac signing backup
//
// The random passphrase is stored in the login keychain as the generic password
// "spacepilot-mac signing backup passphrase" (never printed). macOS asks for your login password once to allow the
// key export. Restore on another Mac:
//   security import spacepilot-mac-signing.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
import CryptoKit
import Foundation
import Security

let name = "spacepilot-mac local signing"
let service = "spacepilot-mac signing backup passphrase"
let outDir = CommandLine.arguments.dropFirst().first ?? NSHomeDirectory() + "/Documents/spacepilot-mac signing backup"
let outFile = outDir + "/spacepilot-mac-signing.p12"

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

// 1. find the identity by its certificate's name
var found: CFTypeRef?
let query: [String: Any] = [kSecClass as String: kSecClassIdentity, kSecMatchLimit as String: kSecMatchLimitAll,
                            kSecReturnRef as String: true]
guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let all = found as? [SecIdentity] else {
    fail("no identities in the keychain")
}
let matches = all.filter { id in
    var cert: SecCertificate?
    SecIdentityCopyCertificate(id, &cert)
    return cert.flatMap { SecCertificateCopySubjectSummary($0) as String? } == name
}
guard matches.count == 1, let identity = matches.first else { fail("expected exactly one '\(name)' identity, found \(matches.count)") }

// 2. passphrase: reuse the stored one (so a re-run doesn't orphan an older backup), else make and store a new one
func storedPassphrase() -> String? {
    var r: CFTypeRef?
    let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                            kSecReturnData as String: true]
    guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
    return String(data: d, encoding: .utf8)
}
var passphrase = storedPassphrase() ?? ""
if passphrase.isEmpty {
    var bytes = [UInt8](repeating: 0, count: 24)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { fail("no random bytes") }
    passphrase = Data(bytes).base64EncodedString()
    let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                              kSecAttrAccount as String: "spacepilot-mac", kSecValueData as String: passphrase.data(using: .utf8)!,
                              kSecAttrLabel as String: service]
    let st = SecItemAdd(add as CFDictionary, nil)
    guard st == errSecSuccess else { fail("couldn't store the passphrase in the keychain (\(st))") }
}

// 3. export (macOS asks for the login password: the key only allows codesign without asking)
var params = SecItemImportExportKeyParameters()
params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
params.passphrase = Unmanaged.passUnretained(passphrase as CFString as AnyObject)
var data: CFData?
let st = SecItemExport(identity, .formatPKCS12, [], &params, &data)
guard st == errSecSuccess, let p12 = data as Data? else { fail("export failed or was denied (\(st))") }

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true,
                                         attributes: [.posixPermissions: 0o700])
guard FileManager.default.createFile(atPath: outFile, contents: p12, attributes: [.posixPermissions: 0o600]) else {
    fail("couldn't write \(outFile)")
}
// 4. check: read the file back in memory only, and compare its certificate with the keychain's
func sha256(_ c: SecCertificate) -> String {
    SHA256.hash(data: SecCertificateCopyData(c) as Data).map { String(format: "%02X", $0) }.joined()
}
var original: SecCertificate?
SecIdentityCopyCertificate(identity, &original)
var items: CFArray?
let opts: [String: Any] = [kSecImportExportPassphrase as String: passphrase, kSecImportToMemoryOnly as String: true]
guard SecPKCS12Import(p12 as CFData, opts as CFDictionary, &items) == errSecSuccess,
      let first = (items as? [[String: Any]])?.first, let back = first[kSecImportItemIdentity as String] else {
    fail("the backup at \(outFile) couldn't be read back")
}
var backCert: SecCertificate?
SecIdentityCopyCertificate(back as! SecIdentity, &backCert)
guard let o = original, let b = backCert, sha256(o) == sha256(b) else { fail("the backup's certificate doesn't match") }
print("\(outFile)\ncertificate SHA-256 \(sha256(o)) (verified, key included)")
