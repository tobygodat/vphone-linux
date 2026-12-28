import SwiftUI

// SwiftUI's ForEach takes views. These take what a map shows.

@MainActor public func ForEach<Data: RandomAccessCollection, ID: Hashable>(
    _ data: Data, id: KeyPath<Data.Element, ID>, @MapContentBuilder content: (Data.Element) -> some MapContent
) -> _MapList { _MapList(_listed: data.flatMap { content($0)._listed }) }

@MainActor public func ForEach<Data: RandomAccessCollection>(
    _ data: Data, @MapContentBuilder content: (Data.Element) -> some MapContent
) -> _MapList where Data.Element: Identifiable { _MapList(_listed: data.flatMap { content($0)._listed }) }
