import Foundation

// Only apps that call one of these link this file, and with it full Foundation.

extension ForEach {
    public func onDelete(perform action: ((IndexSet) -> Void)?) -> ForEach {
        editing { $0.delete = action.map { action in { action(IndexSet($0)) } } }
    }
    public func onMove(perform action: ((IndexSet, Int) -> Void)?) -> ForEach {
        editing { $0.move = action.map { action in { action(IndexSet($0), $1) } } }
    }
}

extension RangeReplaceableCollection where Self: MutableCollection {
    public mutating func remove(atOffsets offsets: IndexSet) {
        var offset = -1
        removeAll { _ in
            offset += 1
            return offsets.contains(offset)
        }
    }
}

extension MutableCollection {
    /// Puts the chosen elements, in their order, before the one that was at `destination`.
    public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let all = Array(self)
        let chosen = source.map { all[$0] }
        let before = all.indices.filter { $0 < destination && !source.contains($0) }.map { all[$0] }
        let after = all.indices.filter { $0 >= destination && !source.contains($0) }.map { all[$0] }
        for (index, element) in zip(Array(indices), before + chosen + after) { self[index] = element }
    }
}
