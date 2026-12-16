import HaloKit

/// The order in which the tracker handles a batch of processes.
enum Lineage {
    /// Parents before their children, so a child finds its parent already claimed. Then by PID.
    static func parentsFirst(_ sightings: [ProcessSighting]) -> [ProcessSighting] {
        let parents = Dictionary(sightings.map { ($0.pid, $0.parent) }, uniquingKeysWith: { first, _ in first })
        let depths = Dictionary(uniqueKeysWithValues: parents.keys.map { ($0, depth(of: $0, in: parents)) })
        return sightings.sorted { (depths[$0.pid] ?? 0, $0.pid) < (depths[$1.pid] ?? 0, $1.pid) }
    }

    /// How many ancestors of a process the batch holds. A loop in the batch stops at its length.
    private static func depth(of pid: Int32, in parents: [Int32: Int32?]) -> Int {
        var depth = 0
        var current = parents[pid] ?? nil
        while let parent = current, parents[parent] != nil, depth < parents.count {
            depth += 1
            current = parents[parent] ?? nil
        }
        return depth
    }
}
