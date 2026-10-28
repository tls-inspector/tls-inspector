// TLSKit
// Copyright (C) Ian Spence and other TLSKit Contributors
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Lesser General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Lesser General Public License for more details.
//
// You should have received a copy of the GNU Lesser General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Foundation
import DNSKit
import CommonCrypto

private struct ThumbprintRecord {
    let thumbprint: String
    let signature: String
    let keyId: UInt8
}

/// A client for interacting with the Root CA API
internal final class RootCAAPIClient: Sendable {
    nonisolated(unsafe) internal static var apiHost = "https://api.tlsinspector.com"
    nonisolated(unsafe) internal static var useDnsCertPin = true
    private static let dnsSignaturePublicKey = Data([
        0x04, 0x1d, 0xa8, 0x52, 0x6c, 0xaa, 0xf2, 0x40, 0x05, 0x42, 0x0c, 0x34, 0xb8,
        0x78, 0xe4, 0xaf, 0x9d, 0xb1, 0x49, 0x58, 0xc1, 0xea, 0xe1, 0xbd, 0xcd, 0x8e,
        0xa3, 0xf4, 0x8a, 0x6f, 0x9e, 0x0b, 0x88, 0xf0, 0x11, 0xbe, 0xab, 0x62, 0x28,
        0x46, 0xc2, 0x85, 0x9d, 0xf4, 0x56, 0xaa, 0xd4, 0x8d, 0xbe, 0x4b, 0x90, 0x91,
        0x21, 0x74, 0x9a, 0x92, 0x8f, 0x31, 0xda, 0x1d, 0x7f, 0x4e, 0x33, 0xd0, 0x12
    ])

    /// Get the latest tag name
    /// - Returns: The latest tag name
    static func getLatestTag() throws -> String {
        let client: CurlClient
        do {
            let expectedCertificates: [Data]
            if useDnsCertPin {
                expectedCertificates = [try getTLSCertificateFingerprint()]
            } else {
                expectedCertificates = []
            }

            client = try CurlClient(url: "\(apiHost)/rootca/latest", expectedCertificates: expectedCertificates)
        } catch {
            printError("[\(#fileID):\(#line)] Error loading curl: \(error)")
            throw error
        }

        struct tagResponseType: Codable {
            let version: String
        }

        let result: CurlResponse
        switch client.get() {
        case .success(let data):
            result = data
        case .failure(let error):
            printError("[\(#fileID):\(#line)] Error getting latest bundle metadata: \(error)")
            throw error
        }

        if result.statusCode != 200 {
            printError("[\(#fileID):\(#line)] HTTP error getting latest bundle metadata: \(result.statusCode)")
            throw TLSKitError.httpError(Int(result.statusCode))
        }

        let response: tagResponseType
        do {
            response = try JSONDecoder().decode(tagResponseType.self, from: result.body)
        } catch {
            printError("[\(#fileID):\(#line)] Unable to parse bundle metadata: \(error)")
            throw TLSKitError.invalidData("\(error)")
        }
        return response.version
    }

    /// Get the metadata for the given tag
    /// - Parameter tag: The tag name or `latest`
    /// - Returns: The metadata
    static func getMetadata(tag: String) throws -> RootCABundleMetadata {
        let client: CurlClient
        do {
            let expectedCertificates: [Data]
            if useDnsCertPin {
                expectedCertificates = [try getTLSCertificateFingerprint()]
            } else {
                expectedCertificates = []
            }

            client = try CurlClient(url: "\(apiHost)/rootca/metadata/\(tag)", expectedCertificates: expectedCertificates)
        } catch {
            printError("[\(#fileID):\(#line)] Error loading curl: \(error)")
            throw error
        }

        let result: CurlResponse
        switch client.get() {
        case .success(let data):
            result = data
        case .failure(let error):
            printError("[\(#fileID):\(#line)] Error getting \(tag) bundle metadata: \(error)")
            throw error
        }

        if result.statusCode != 200 {
            printError("[\(#fileID):\(#line)] HTTP error getting \(tag) bundle metadata: \(result.statusCode)")
            throw TLSKitError.httpError(Int(result.statusCode))
        }

        let metadata: RootCABundleMetadata
        do {
            metadata = try JSONDecoder().decode(RootCABundleMetadata.self, from: result.body)
        } catch {
            printError("[\(#fileID):\(#line)] Unable to parse bundle metadata: \(error)")
            throw TLSKitError.invalidData("\(error)")
        }
        return metadata
    }

    static func downloadMetadataAndSignature(tag: String, downloadedBundleDirectory: URL) throws {
        // Download the bundle
        let fileName = "bundle_metadata.json"
        var filePath = downloadedBundleDirectory.appendingPathComponent(fileName)
        var url = "\(apiHost)/rootca/asset/\(tag)/\(fileName)"
        printDebug("[\(#fileID):\(#line)] Downloading \(url) to \(filePath)")
        var client = try CurlClient(url: url)
        var size = try client.downloadFile(filePath)
        printDebug("[\(#fileID):\(#line)] Saved \(size)B to \(filePath)")

        // Download the signature
        filePath = downloadedBundleDirectory.appendingPathComponent(fileName+".sig")
        url = "\(apiHost)/rootca/asset/\(tag)/\(fileName).sig"
        printDebug("[\(#fileID):\(#line)] Downloading \(url) to \(filePath)")

        let expectedCertificates: [Data]
        if useDnsCertPin {
            expectedCertificates = [try getTLSCertificateFingerprint()]
        } else {
            expectedCertificates = []
        }

        client = try CurlClient(url: url, expectedCertificates: expectedCertificates)
        size = try client.downloadFile(filePath)
        printDebug("[\(#fileID):\(#line)] Saved \(size)B to \(filePath)")
    }

    static func downloadBundles(tag: String, metadata: RootCABundleMetadata, downloadedBundleDirectory: URL) throws {
        let queue = OperationQueue()
        let appleError: AtomicVar<Error> = .init()
        let googleError: AtomicVar<Error> = .init()
        let microsoftError: AtomicVar<Error> = .init()
        let mozillaError: AtomicVar<Error> = .init()
        let tlsInspectorError: AtomicVar<Error> = .init()

        queue.addOperation {
            do {
                try RootCAAPIClient.downloadVendor(tag, vendor: metadata.apple, to: downloadedBundleDirectory)
            } catch {
                appleError.Set(newValue: error)
            }
        }

        queue.addOperation {
            do {
                try RootCAAPIClient.downloadVendor(tag, vendor: metadata.google, to: downloadedBundleDirectory)
            } catch {
                googleError.Set(newValue: error)
            }
        }

        queue.addOperation {
            do {
                try RootCAAPIClient.downloadVendor(tag, vendor: metadata.microsoft, to: downloadedBundleDirectory)
            } catch {
                microsoftError.Set(newValue: error)
            }
        }

        queue.addOperation {
            do {
                try RootCAAPIClient.downloadVendor(tag, vendor: metadata.mozilla, to: downloadedBundleDirectory)
            } catch {
                mozillaError.Set(newValue: error)
            }
        }

        queue.addOperation {
            do {
                try RootCAAPIClient.downloadVendor(tag, vendor: metadata.tls_inspector, to: downloadedBundleDirectory)
            } catch {
                tlsInspectorError.Set(newValue: error)
            }
        }

        printDebug("[\(#fileID):\(#line)] Waiting for downloads...")
        queue.waitUntilAllOperationsAreFinished()
        if let error = appleError.Get() {
            throw error
        }
        if let error = googleError.Get() {
            throw error
        }
        if let error = microsoftError.Get() {
            throw error
        }
        if let error = mozillaError.Get() {
            throw error
        }
        if let error = tlsInspectorError.Get() {
            throw error
        }
        printDebug("[\(#fileID):\(#line)] Downloads complete")
    }

    /// Download the pem bundle & signature for the given vendor
    /// - Parameters:
    ///   - tag: The tag name or `latest`
    ///   - vendor: The vendor
    ///   - destination: The destination directory
    static func downloadVendor(_ tag: String, vendor: RootCABundleMetadataVendor, to destination: URL) throws {
        guard let fileName = vendor.bundles.keys.first(where: { name in
            return name.hasSuffix(".pem")
        }) else {
            throw TLSKitError.invalidData("No pem file found for vendor")
        }

        // Download the bundle
        var filePath = destination.appendingPathComponent(fileName)
        var url = "\(apiHost)/rootca/asset/\(tag)/\(fileName)"
        printDebug("[\(#fileID):\(#line)] Downloading \(url) to \(filePath)")

        let expectedCertificates: [Data]
        if useDnsCertPin {
            expectedCertificates = [try getTLSCertificateFingerprint()]
        } else {
            expectedCertificates = []
        }

        var client = try CurlClient(url: url, expectedCertificates: expectedCertificates)
        var size = try client.downloadFile(filePath)
        printDebug("[\(#fileID):\(#line)] Saved \(size)B to \(filePath)")

        // Download the signature
        filePath = destination.appendingPathComponent(fileName+".sig")
        url = "\(apiHost)/rootca/asset/\(tag)/\(fileName).sig"
        printDebug("[\(#fileID):\(#line)] Downloading \(url) to \(filePath)")
        client = try CurlClient(url: url, expectedCertificates: expectedCertificates)
        size = try client.downloadFile(filePath)
        printDebug("[\(#fileID):\(#line)] Saved \(size)B to \(filePath)")
    }

    static func getTLSCertificateFingerprint() throws -> Data {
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
            var thumbprintSha256 = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            thumbprint.withUnsafeBytes {
                _ = CC_SHA256($0.baseAddress, CC_LONG(thumbprint.count), &thumbprintSha256)
            }
            guard let signature = Data(hex: thumbprintRecord.signature) else {
                printError("[\(#fileID):\(#line)] Unable to parse signature of thumbprint DNS record")
                throw TLSKitError.internalError("Unable to parse public key")
            }

            var verifyError: Unmanaged<CFError>?
            let verified = SecKeyVerifySignature(key, .ecdsaSignatureDigestX962SHA256, Data(thumbprintSha256) as CFData, signature as CFData, &verifyError)

            if !verified {
                printError("[\(#fileID):\(#line)] Unable to verify signature of thumbprint DNS record")
                throw TLSKitError.responseError("TLS signature did not verify")
            }

            printDebug("[\(#fileID):\(#line)] Verified TLS thumbprint for tlsinspector.com with \(thumbprintRecord.thumbprint)")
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
