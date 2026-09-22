//
//  Array+RemovingNested.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 22.09.26.
//

extension Array {
    /// Drops duplicate paths and items inside another item's path (removing the parent already covers them).
    func removingNested(path: (Element) -> String) -> [Element] {
        let paths = map(path)
        var seen = Set<String>()
        var result: [Element] = []
        for (item, itemPath) in zip(self, paths) {
            guard seen.insert(itemPath).inserted else { continue }
            if paths.contains(where: { $0 != itemPath && itemPath.hasPrefix($0 + "/") }) { continue }
            result.append(item)
        }
        return result
    }
}
