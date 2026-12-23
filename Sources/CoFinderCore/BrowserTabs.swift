import Foundation

public enum HistoryStep: Sendable { case new, back, forward }

/// Ein Tab: aktueller Ort, Verlauf und aufgeklappte Ordner.
public struct BrowserTab: Sendable {
    public private(set) var location: Location
    public private(set) var back: [Location] = []
    public private(set) var forward: [Location] = []
    public var expanded: Set<String> = []

    public init(_ location: Location) { self.location = location }

    /// Wechselt den Ort und führt den Verlauf nach. Derselbe Ort noch einmal ändert nichts.
    public mutating func move(to target: Location, _ step: HistoryStep) {
        guard target != location else { return }
        switch step {
        case .new:
            back.append(location)
            forward = []
        case .back:
            _ = back.popLast()
            forward.append(location)
        case .forward:
            _ = forward.popLast()
            back.append(location)
        }
        location = target
    }
}

/// Die Tabs einer Hälfte. Es gibt immer mindestens einen.
public struct TabList: Sendable {
    public private(set) var tabs: [BrowserTab]
    public private(set) var index = 0

    public init(start: Location) { tabs = [BrowserTab(start)] }

    public var current: BrowserTab {
        get { tabs[index] }
        set { tabs[index] = newValue }
    }

    /// Öffnet rechts daneben einen neuen Tab am selben Ort und wechselt dorthin.
    public mutating func openNew() {
        tabs.insert(BrowserTab(current.location), at: index + 1)
        index += 1
    }

    public mutating func select(_ position: Int) {
        if tabs.indices.contains(position) { index = position }
    }

    public mutating func close(at position: Int) {
        guard tabs.count > 1, tabs.indices.contains(position) else { return }
        tabs.remove(at: position)
        index = position < index ? index - 1 : min(index, tabs.count - 1)
    }
}
