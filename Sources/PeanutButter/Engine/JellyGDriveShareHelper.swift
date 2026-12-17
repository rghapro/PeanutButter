import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum JellyGDriveShareHelper {
    public static let workerBaseURL = "https://jelly-gdrive-proxy.rghapro.workers.dev"

    public struct VerificationResult: Sendable, Equatable {
        public let folderName: String
        public let setlistCount: Int
    }

    public enum VerificationError: LocalizedError {
        case invalidURL
        case invalidResponse
        case serverError(String)

        public var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Invalid Google Drive folder ID."
            case .invalidResponse:
                return "Unexpected response from Jelly Cloud proxy."
            case .serverError(let message):
                return message
            }
        }
    }

    private struct ManifestResponse: Decodable {
        let folderName: String?
        let setlists: [ManifestSetlistStub]?
        let error: String?
    }

    private struct ManifestSetlistStub: Decodable {
        let id: String?
    }

    public static func extractFolderId(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let patterns = [
            "^([A-Za-z0-9_-]{10,128})$",
            "/folders/([A-Za-z0-9_-]{10,128})",
            "[?&](?:id|folder)=([A-Za-z0-9_-]{10,128})"
        ]

        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
                  let match = regex.firstMatch(in: trimmed, options: [], range: range),
                  match.numberOfRanges >= 2,
                  let captureRange = Range(match.range(at: 1), in: trimmed) else {
                continue
            }
            return String(trimmed[captureRange])
        }
        return nil
    }

    public static func makeJellyJoinURL(folderId: String, folderName: String?) -> URL? {
        var components = URLComponents(string: "\(workerBaseURL)/join")
        var items = [URLQueryItem(name: "folder", value: folderId)]
        if let name = folderName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            items.append(URLQueryItem(name: "name", value: name))
        }
        components?.queryItems = items
        return components?.url
    }

    public static func makeQRCodeImage(for string: String, size: NSSize = NSSize(width: 220, height: 220)) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let cgImage = context.createCGImage(output, from: output.extent) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: size)
    }

    public static func verifyFolder(folderId: String) async throws -> VerificationResult {
        guard let url = URL(string: "\(workerBaseURL)/v1/folder/\(folderId)/manifest?refresh=1") else {
            throw VerificationError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12.0

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VerificationError.invalidResponse
        }

        let decoded = try? JSONDecoder().decode(ManifestResponse.self, from: data)
        if http.statusCode == 200 {
            let name = decoded?.folderName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return VerificationResult(
                folderName: (name?.isEmpty == false ? name! : "Jelly"),
                setlistCount: decoded?.setlists?.count ?? 0
            )
        }

        let message = decoded?.error?.trimmingCharacters(in: .whitespacesAndNewlines)
        throw VerificationError.serverError(
            (message?.isEmpty == false ? message! : "HTTP \(http.statusCode) while verifying folder.")
        )
    }
}
