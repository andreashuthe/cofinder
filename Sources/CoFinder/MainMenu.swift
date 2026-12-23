import AppKit

@MainActor
enum MainMenu {
    static func key(_ code: Int) -> String { String(Character(UnicodeScalar(UInt32(code))!)) }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        for item in items { menu.addItem(item) }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }

    static func build() -> NSMenu {
        typealias Main = MainWindowController
        let bar = NSMenu()
        bar.addItem(menu("CoFinder", [
            item("Über CoFinder", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Einstellungen …", #selector(AppDelegate.showSettings(_:)), ","),
            .separator(),
            item("CoFinder ausblenden", #selector(NSApplication.hide(_:)), "h"),
            item("CoFinder beenden", #selector(NSApplication.terminate(_:)), "q")
        ]))
        bar.addItem(menu("Ablage", [
            item("Neuer Tab", #selector(Main.newTab(_:)), "t"),
            item("Tab schließen", #selector(Main.closeTab(_:)), "w"),
            .separator(),
            item("Ansehen", #selector(Main.viewFile(_:)), key(NSF3FunctionKey), []),
            item("Öffnen mit festgelegtem Programm", #selector(Main.editFile(_:)), key(NSF4FunctionKey), []),
            item("Öffnen", #selector(Main.openSelection(_:)), key(NSDownArrowFunctionKey)),
            .separator(),
            item("In andere Hälfte kopieren …", #selector(Main.copyFiles(_:)), key(NSF5FunctionKey), []),
            item("In andere Hälfte bewegen …", #selector(Main.moveFiles(_:)), key(NSF6FunctionKey), []),
            item("Umbenennen …", #selector(Main.renameFile(_:)), key(NSF6FunctionKey), .shift),
            item("Neuer Ordner …", #selector(Main.newFolder(_:)), key(NSF7FunctionKey), []),
            item("In den Papierkorb legen …", #selector(Main.trashFiles(_:)), key(NSF8FunctionKey), []),
            .separator(),
            item("Dateien vergleichen", #selector(Main.compareFiles(_:)), key(NSF3FunctionKey), .option),
            item("Ordner vergleichen", #selector(Main.compareFolders(_:)), key(NSF2FunctionKey), .shift),
            .separator(),
            item("Suchen …", #selector(Main.searchFiles(_:)), "f"),
            item("Im Finder zeigen", #selector(Main.revealInFinder(_:)), "r", [.command, .shift]),
            item("Zur Seitenleiste hinzufügen", #selector(Main.addFavorite(_:)), "t", [.command, .control])
        ]))
        bar.addItem(menu("Bearbeiten", [
            item("Ausschneiden", #selector(NSText.cut(_:)), "x"),
            item("Kopieren", #selector(NSText.copy(_:)), "c"),
            item("Einsetzen", #selector(NSText.paste(_:)), "v"),
            item("Dateipfad kopieren", #selector(Main.copyPath(_:)), "c", [.command, .option]),
            item("Alles auswählen", #selector(NSText.selectAll(_:)), "a")
        ]))
        bar.addItem(menu("Darstellung", [
            item("Unsichtbare Dateien einblenden", #selector(Main.toggleHidden(_:)), ".", [.command, .shift]),
            item("Ordner zuerst", #selector(Main.toggleFoldersFirst(_:))),
            item("Aktualisieren", #selector(Main.refresh(_:)), "r"),
            .separator(),
            item("Seitenleiste ein-/ausblenden", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control])
        ]))
        bar.addItem(menu("Gehe zu", [
            item("Zurück", #selector(Main.goBack(_:)), "["),
            item("Vorwärts", #selector(Main.goForward(_:)), "]"),
            item("Übergeordneter Ordner", #selector(Main.goUp(_:)), key(NSUpArrowFunctionKey)),
            .separator(),
            item("Gehe zum Ordner …", #selector(Main.goToFolder(_:)), "g", [.command, .shift]),
            item("Andere Hälfte auf denselben Ort", #selector(Main.mirrorLocation(_:)), "=", .command)
        ]))
        let window = menu("Fenster", [
            item("Im Dock ablegen", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Vollbild", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        ])
        bar.addItem(window)
        NSApp.windowsMenu = window.submenu
        return bar
    }
}
