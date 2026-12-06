import Foundation
import DNSKit
import CommonCrypto

private struct ThumbprintRecord {
    let thumbprint: String
    let signature: String
    let keyId: UInt8
}

internal final class TLSInspectorAPI {
#if DEBUG
    nonisolated(unsafe) internal static var apiHost = "https://api.tlsinspector.com"
    nonisolated(unsafe) internal static var useDnsCertPin = true
#else
    internal static let apiHost = "https://api.tlsinspector.com"
    internal static let useDnsCertPin = true
#endif
    private static let cachedThumbprint = AtomicVar<String>()

    private static let dnsSignaturePublicKey = Data([
        0x04, 0xa5, 0xa3, 0x7d, 0x4d, 0x71, 0x24, 0x71, 0xcc, 0xb2, 0x75, 0x5f, 0x7e, 0x29,
        0x6f, 0x7c, 0x79, 0x6c, 0x26, 0x9b, 0xd2, 0xdd, 0x5b, 0x25, 0xe8, 0xc1, 0xeb, 0x91,
        0xe8, 0x61, 0xe9, 0x59, 0x8a, 0x54, 0xf8, 0x70, 0x64, 0x74, 0xc1, 0xc2, 0xcc, 0x43,
        0xa7, 0x31, 0xba, 0xf3, 0xd8, 0x28, 0x66, 0x9f, 0x7d, 0x86, 0xf7, 0x6d, 0xaf, 0x01,
        0xcc, 0x96, 0x16, 0xb9, 0xae, 0xee, 0x53, 0x73, 0x89, 0x32, 0xef, 0x1a, 0xb2, 0xf2,
        0x19, 0xb7, 0x2d, 0x74, 0x24, 0x15, 0x83, 0x1c, 0xac, 0xb0, 0x6d, 0x86, 0x4a, 0xaa,
        0xd2, 0xd4, 0x05, 0x3a, 0x00, 0x16, 0x83, 0xcb, 0xbe, 0x9f, 0xeb, 0xbd, 0x7a
    ])

    public static func httpGet(_ path: String) throws -> (Data, Int32) {
        let client: CurlClient
        do {
            let expectedCertificates: [Data]
            if useDnsCertPin {
                expectedCertificates = [try getTLSCertificateFingerprint()]
            } else {
                expectedCertificates = []
            }

            client = try CurlClient(url: "\(apiHost)\(path)", expectedCertificates: expectedCertificates)
        } catch {
            printError("[\(#fileID):\(#line)] Error loading curl: \(error)")
            throw error
        }

        let result: CurlResponse
        switch client.get() {
        case .success(let data):
            result = data
        case .failure(let error):
            throw error
        }

        printDebug("[\(#fileID):\(#line)] HTTP GET \(apiHost)\(path) --> \(result.statusCode)")

        return (result.body, result.statusCode)
    }

    public static func downloadFile(_ path: String, destination: URL) throws -> Int {
        let client: CurlClient
        do {
            let expectedCertificates: [Data]
            if useDnsCertPin {
                expectedCertificates = [try getTLSCertificateFingerprint()]
            } else {
                expectedCertificates = []
            }

            client = try CurlClient(url: "\(apiHost)\(path)", expectedCertificates: expectedCertificates)
        } catch {
            printError("[\(#fileID):\(#line)] Error loading curl: \(error)")
            throw error
        }

        return try client.downloadFile(destination)
    }

    private static func getTLSCertificateFingerprint() throws -> Data {
        if let cached = cachedThumbprint.Get() {
            return Data(hex: cached)!
        }

        printDebug("[\(#fileID):\(#line)] Getting TLS thumbprint records for tlsinspector.com.")
        let reply = try SystemResolver.query(question: Question(name: "tlsinspector.com", recordType: .TXT))
        if reply.responseCode != .NOERROR {
            printError("[\(#fileID):\(#line)] DNS rcode \(reply.responseCode)")
            throw TLSKitError.responseError("DNS lookup error")
        }

        var keyError: Unmanaged<CFError>?
        let keyAttributes = [
            kSecAttrKeyType: kSecAttrKeyTypeEC,
            kSecAttrKeyClass: kSecAttrKeyClassPublic
        ] as CFDictionary
        guard let key = SecKeyCreateWithData(dnsSignaturePublicKey as CFData, keyAttributes, &keyError) else {
            fatalError("Unable to parse public key")
        }

        for answer in reply.answers {
            guard let data = answer.data as? TXTRecordData else { continue }
            guard let thumbprintRecord = try? parseThumbprintRecord(data.text) else { continue }
            guard let thumbprint = Data(hex: thumbprintRecord.thumbprint) else { continue }
            guard let signature = Data(hex: thumbprintRecord.signature) else {
                printError("[\(#fileID):\(#line)] Unable to parse signature of thumbprint DNS record")
                throw TLSKitError.internalError("Unable to parse public key")
            }

            var verifyError: Unmanaged<CFError>?
            let verified = SecKeyVerifySignature(key, .ecdsaSignatureDigestX962SHA256, thumbprint as CFData, signature as CFData, &verifyError)

            if !verified {
                printError("[\(#fileID):\(#line)] Unable to verify signature of thumbprint DNS record")
                throw TLSKitError.responseError("TLS signature did not verify")
            }

            printDebug("[\(#fileID):\(#line)] Verified TLS thumbprint for tlsinspector.com with \(thumbprintRecord.thumbprint)")
            cachedThumbprint.Set(newValue: thumbprintRecord.thumbprint)
            return thumbprint
        }

        printError("[\(#fileID):\(#line)] Unable to find valid thumbprint DNS record")
        throw TLSKitError.responseError("DNS lookup error")
    }

    private static func parseThumbprintRecord(_ record: String) throws -> ThumbprintRecord {
        let keyParts = record.split(separator: ";")
        if keyParts.count != 2 {
            throw TLSKitError.invalidData("DNS lookup error")
        }
        let components = keyParts[1].split(separator: ",")

        var thumbprint: String?
        var signature: String?
        var keyId: UInt8?

        for component in components {
            let kvPair = component.split(separator: "=")
            if kvPair.count != 2 {
                continue
            }
            let key = kvPair[0]
            let value = kvPair[1]

            switch key {
            case "sha256":
                thumbprint = String(value)
            case "sig":
                signature = String(value)
            case "keyId":
                keyId = UInt8.init(value)
            default:
                break
            }
        }

        guard let thumbprint = thumbprint, let signature = signature, let keyId = keyId else {
            throw TLSKitError.invalidData("DNS lookup error")
        }

        return ThumbprintRecord(thumbprint: thumbprint, signature: signature, keyId: keyId)
    }
}
