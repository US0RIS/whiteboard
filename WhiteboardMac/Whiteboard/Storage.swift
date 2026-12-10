import Foundation

/// Saves the board as plain JSON files in ~/Library/Application Support/Whiteboard.
/// board.json holds every board's elements; each image or file lives in assets/<id>.json
/// so a save only rewrites the assets that changed.
final class Storage {
    let root: URL
    let assetsDir: URL
    private let queue = DispatchQueue(label: "whiteboard.storage", qos: .utility)

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        root = base.appendingPathComponent("Whiteboard", isDirectory: true)
        assetsDir = root.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
    }

    var boardURL: URL { root.appendingPathComponent("board.json") }
    var backupURL: URL { root.appendingPathComponent("board.backup.json") }

    static func safeID(_ id: String) -> String? {
        guard !id.isEmpty, id.count <= 128 else { return nil }
        let ok = id.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122) || s == "-" || s == "_"
        }
        return ok ? id : nil
    }

    /// Keeps a copy of the last board from the previous launch, in case anything goes wrong.
    func backupBoard() {
        queue.async { [boardURL = self.boardURL, backupURL = self.backupURL] in
            let fm = FileManager.default
            guard fm.fileExists(atPath: boardURL.path) else { return }
            try? fm.removeItem(at: backupURL)
            try? fm.copyItem(at: boardURL, to: backupURL)
        }
    }

    func readBoard() -> Data? {
        queue.sync { try? Data(contentsOf: boardURL) }
    }

    func readAsset(_ id: String) -> Data? {
        guard let safe = Storage.safeID(id) else { return nil }
        let url = assetsDir.appendingPathComponent(safe + ".json")
        return queue.sync { try? Data(contentsOf: url) }
    }

    func save(board: String, assets: [(String, String)], keep: [String]?) {
        queue.async { [assetsDir = self.assetsDir, boardURL = self.boardURL] in
            for (id, json) in assets {
                guard let safe = Storage.safeID(id) else { continue }
                try? Data(json.utf8).write(to: assetsDir.appendingPathComponent(safe + ".json"), options: .atomic)
            }
            try? Data(board.utf8).write(to: boardURL, options: .atomic)
            guard let keep else { return }
            let keepSet = Set(keep.compactMap(Storage.safeID).map { $0 + ".json" })
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(atPath: assetsDir.path) {
                for name in files where name.hasSuffix(".json") && !keepSet.contains(name) {
                    try? fm.removeItem(at: assetsDir.appendingPathComponent(name))
                }
            }
        }
    }

    /// Waits for pending writes to finish.
    func flush() { queue.sync {} }
}
