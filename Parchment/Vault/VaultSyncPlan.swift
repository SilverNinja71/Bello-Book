import Foundation

/// Works out what a sync between the vault on this device and the same vault in a cloud
/// folder has to do. It only decides; `VaultStore` carries the decisions out.
///
/// For each file it compares three things: the file here, the file there, and what both
/// looked like after the last sync (the record). That is what lets it tell "changed here"
/// from "changed there", and "deleted there" from "new here".
enum VaultSyncPlan {

    struct FileState: Equatable {
        var modified: Date
    }

    /// What a file looked like on both sides when it was last in step.
    struct Record: Codable, Equatable {
        var localModified: Date
        var remoteModified: Date
    }

    enum Action: Equatable {
        /// Send the file here to the cloud folder.
        case upload(String)
        /// Fetch the cloud folder's file.
        case download(String)
        /// Changed on both sides: keep the cloud's version beside ours as a "(conflict)" copy,
        /// then send ours.
        case keepBoth(String)
        /// Present on both sides but never synced: fetch and compare. The same text needs
        /// nothing; different text is kept as two notes.
        case compare(String)
        /// Deleted in the cloud folder since the last sync, untouched here: remove it here too.
        case removeLocal(String)
        /// Deleted here since the last sync, untouched there: remove it there too.
        case removeRemote(String)
        /// Gone on both sides: drop the record.
        case forget(String)
    }

    static func actions(local: [String: FileState], remote: [String: FileState], records: [String: Record]) -> [Action] {
        var actions: [Action] = []
        for path in Set(local.keys).union(remote.keys).union(records.keys).sorted() {
            let here = local[path], there = remote[path], record = records[path]
            let changedHere = here.map { state in record.map { state.modified.timeIntervalSince($0.localModified) > 0.5 } ?? true } ?? false
            let changedThere = there.map { state in record.map { state.modified.timeIntervalSince($0.remoteModified) > 1 } ?? true } ?? false

            switch (here != nil, there != nil, record != nil) {
            case (true, true, true):
                if changedHere && changedThere {
                    actions.append(.keepBoth(path))
                } else if changedHere {
                    actions.append(.upload(path))
                } else if changedThere {
                    actions.append(.download(path))
                }
            case (true, true, false):
                actions.append(.compare(path))
            case (true, false, true):
                // Deleted there. What was changed here since is worth more than the deletion.
                actions.append(changedHere ? .upload(path) : .removeLocal(path))
            case (true, false, false):
                actions.append(.upload(path))
            case (false, true, true):
                // Deleted here. What was changed there since comes back.
                actions.append(changedThere ? .download(path) : .removeRemote(path))
            case (false, true, false):
                actions.append(.download(path))
            case (false, false, true):
                actions.append(.forget(path))
            case (false, false, false):
                break
            }
        }
        return actions
    }

    /// "Plan.md" → "Plan (conflict).md", or "Plan (conflict 2).md" if that is taken.
    static func conflictName(for path: String, taken: (String) -> Bool) -> String {
        let folder = Vault.folder(of: path)
        let ext = (path as NSString).pathExtension
        let title = Vault.title(of: path)
        var candidate = Vault.join(folder, "\(title) (conflict).\(ext)")
        var counter = 2
        while taken(candidate) {
            candidate = Vault.join(folder, "\(title) (conflict \(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }
}
