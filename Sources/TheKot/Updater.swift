import AppKit
import Security

/// Updates the app from GitHub Releases: looks for a newer "vX.Y" release with a the-kot.zip asset,
/// checks that it is signed with the same certificate as the running app, and replaces the app in place.
/// The repository comes from the "UpdateRepository" key in Info.plist ("owner/name"); without it updates are off.
@MainActor
final class Updater {
    struct Release {
        let version: String
        let assetURL: URL
    }

    static let appName = "the kot"
    private static let assetName = "the-kot.zip"

    enum State {
        case idle
        case checking
        case available(Release)
        case installing
    }

    private(set) var state: State = .idle
    var onChange: (() -> Void)?
    private var timer: Timer?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private var repository: String? {
        (Bundle.main.object(forInfoDictionaryKey: "UpdateRepository") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    var isConfigured: Bool { repository != nil }

    /// The project page on GitHub.
    var projectURL: URL? { repository.flatMap { URL(string: "https://github.com/\($0)") } }

    /// Automatic checks happen once a day. The time of the last successful check is kept across restarts,
    /// so relaunching the app doesn't check again; a failed check (no network) is retried within an hour.
    func start() {
        guard isConfigured else { return }
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
    }

    private static let lastCheckKey = "lastUpdateCheck"
    private static let checkInterval: TimeInterval = 24 * 3600

    private func checkIfDue() {
        guard case .idle = state else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) >= Self.checkInterval else { return }
        Task { _ = await check() }
    }

    /// Returns a message for the user.
    func check() async -> String {
        guard let repository, let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            return "Обновления не настроены"
        }
        set(.checking)
        do {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                set(.idle)
                return status == 404 ? "На GitHub пока нет выпусков" : "GitHub ответил с ошибкой \(status)"
            }
            let payload = try JSONDecoder().decode(ReleasePayload.self, from: data)
            let version = payload.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard Self.isVersion(version, newerThan: Self.currentVersion),
                  let asset = payload.assets.first(where: { $0.name == Self.assetName }) else {
                // Only an up-to-date result counts: a found but not installed update is looked up again
                // at the next launch, so the dot doesn't vanish after a restart.
                UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
                set(.idle)
                return "Установлена последняя версия \(Self.currentVersion)"
            }
            set(.available(Release(version: version, assetURL: asset.url)))
            return "Доступна версия \(version)"
        } catch {
            set(.idle)
            return "Не удалось проверить обновления: \(error.localizedDescription)"
        }
    }

    /// Downloads and installs the release, then restarts the app. Returns an error message if it failed.
    func install(_ release: Release) async -> String? {
        set(.installing)
        do {
            let target = Bundle.main.bundleURL
            let folder = target.deletingLastPathComponent()
            guard FileManager.default.isWritableFile(atPath: folder.path) else {
                throw UpdateError("нет прав на запись в \(folder.path)")
            }
            let (zip, response) = try await URLSession.shared.download(from: release.assetURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("файл не скачался") }

            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("TheKotUpdate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
            let newApp = work.appendingPathComponent("\(Self.appName).app")
            try Self.verifySameSigner(newApp)

            // Swap the app once this process has quit, then start the new one. The old app is removed only
            // after the new one is fully copied next to it.
            let destination = folder.appendingPathComponent("\(Self.appName).app")
            let script = """
                while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
                rm -rf "$2.new"
                /usr/bin/ditto "$1" "$2.new" || exit 1
                rm -rf "$3" "$2" && mv "$2.new" "$2"
                /usr/bin/xattr -dr com.apple.quarantine "$2" 2>/dev/null
                /usr/bin/open "$2"
                rm -rf "$4"
                """
            let swap = Process()
            swap.executableURL = URL(fileURLWithPath: "/bin/sh")
            swap.arguments = ["-c", script, "sh", newApp.path, destination.path, target.path, work.path]
            try swap.run()
            NSApp.terminate(nil)
            return nil
        } catch {
            set(.available(release))
            return "Не удалось обновить: \(error.localizedDescription)"
        }
    }

    struct HistoryEntry {
        let version: String
        let date: Date?
        let notes: String
    }

    /// All published versions, newest first, for the change history in "About". Nil if GitHub can't be reached.
    func history() async -> [HistoryEntry]? {
        guard let repository,
              let url = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let payloads = try? JSONDecoder().decode([ReleasePayload].self, from: data) else { return nil }
        let dates = ISO8601DateFormatter()
        return payloads
            .map { HistoryEntry(version: $0.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV")),
                                date: $0.publishedAt.flatMap { dates.date(from: $0) },
                                notes: Self.cleanNotes($0.body)) }
            .sorted { Self.isVersion($0.version, newerThan: $1.version) }
    }

    /// Release notes without the install hints meant for the GitHub page and without Markdown marks.
    private static func cleanNotes(_ body: String?) -> String {
        var text = body ?? ""
        for marker in ["\n---", "**Уже установлено?**"] {
            if let range = text.range(of: marker) { text = String(text[..<range.lowerBound]) }
        }
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "\r", with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Без описания." : text
    }

    private func set(_ state: State) {
        self.state = state
        onChange?()
    }

    static func isVersion(_ version: String, newerThan current: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    /// The download must satisfy the running app's designated requirement: same bundle ID, same certificate.
    /// Anything else (a tampered or foreign build) is refused.
    private static func verifySameSigner(_ app: URL) throws {
        var selfCode: SecCode?
        var selfStatic: SecStaticCode?
        var requirement: SecRequirement?
        var newCode: SecStaticCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
              SecCodeCopyStaticCode(selfCode, [], &selfStatic) == errSecSuccess, let selfStatic,
              SecCodeCopyDesignatedRequirement(selfStatic, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &newCode) == errSecSuccess, let newCode
        else { throw UpdateError("не удалось проверить подпись") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(newCode, flags, requirement) == errSecSuccess else {
            throw UpdateError("подпись новой версии не совпадает с текущей")
        }
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError("архив не распаковался") }
    }

    private struct ReleasePayload: Decodable {
        let tagName: String
        let body: String?
        let publishedAt: String?
        let assets: [Asset]

        struct Asset: Decodable {
            let name: String
            let url: URL

            enum CodingKeys: String, CodingKey {
                case name
                case url = "browser_download_url"
            }
        }

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case body
            case publishedAt = "published_at"
            case assets
        }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
