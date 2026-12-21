import XCTest

/// Richtet auf dem eigenen iPhone die Automation „Notizen wird geschlossen → Notizen suchen → Notizen an Erinna“ ein,
/// indem der Test die App Kurzbefehle bedient. Er läuft nur, wenn man ihn ausdrücklich startet:
///   xcodebuild test … -only-testing:ErinnaUITests/NotesAutomationSetup/testCreateNotesAutomation
/// Jede Zeile beginnt mit „ERINNA-UI:“ (zum Filtern). Findet der Test etwas nicht, listet er, was gerade auf dem
/// Bildschirm von Kurzbefehle steht, und hängt ein Bildschirmfoto an das Testergebnis.
/// Er liest und schreibt keine Notizen und gibt keine Notizinhalte aus; aus der Notizen-App wird nichts aufgelistet.
final class NotesAutomationSetup: XCTestCase {
    let sc = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: Hilfen

    func log(_ s: String) { print("ERINNA-UI: " + s) }

    func typeName(_ t: XCUIElement.ElementType) -> String {
        switch t {
        case .button: return "Knopf"
        case .cell: return "Zelle"
        case .staticText: return "Text"
        case .textField: return "Feld"
        case .searchField: return "Suchfeld"
        case .switch: return "Schalter"
        case .navigationBar: return "Leiste"
        default: return "\(t.rawValue)"
        }
    }

    /// Was gerade in Kurzbefehle sichtbar ist (Knöpfe, Zellen, Texte, Felder, Schalter), plus Bildschirmfoto im Testergebnis
    func dump(_ title: String, app: XCUIApplication? = nil) {
        let a = app ?? sc
        log("--- Bildschirm: \(title)")
        let types: [XCUIElement.ElementType] = [.navigationBar, .button, .cell, .staticText, .textField, .searchField, .switch]
        var seen = Set<String>()
        for t in types {
            for e in a.descendants(matching: t).allElementsBoundByIndex.prefix(60) where e.exists {
                let l = e.label.isEmpty ? e.identifier : e.label
                guard !l.isEmpty else { continue }
                if seen.insert("\(t.rawValue)|\(l)").inserted {
                    let v = (e.value as? String).map { $0.isEmpty ? "" : " = \($0)" } ?? ""
                    log("  [\(typeName(t))] \(l)\(v)\(e.isSelected ? " (gewählt)" : "")\(e.isHittable ? "" : " (nicht antippbar)")")
                }
            }
        }
        let shot = XCTAttachment(screenshot: a.screenshot())
        shot.name = title
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Erstes antippbares Element mit einem dieser Namen: erst genau, dann „enthält“. Wartet bis `timeout`.
    func find(_ labels: [String], in app: XCUIApplication? = nil,
              types: [XCUIElement.ElementType] = [.button, .cell, .staticText, .other],
              timeout: TimeInterval = 6) -> XCUIElement? {
        let a = app ?? sc
        let end = Date().addingTimeInterval(timeout)
        repeat {
            for exact in [true, false] {
                for l in labels {
                    for t in types {
                        let p = exact ? NSPredicate(format: "label ==[c] %@ OR identifier ==[c] %@", l, l)
                                      : NSPredicate(format: "label CONTAINS[c] %@", l)
                        let e = a.descendants(matching: t).matching(p).firstMatch
                        if e.exists && e.isHittable { return e }
                    }
                }
            }
            usleep(300_000)
        } while Date() < end
        return nil
    }

    @discardableResult
    func tap(_ labels: [String], step: String, in app: XCUIApplication? = nil,
             types: [XCUIElement.ElementType] = [.button, .cell, .staticText, .other],
             timeout: TimeInterval = 6, optional: Bool = false) -> Bool {
        if let e = find(labels, in: app, types: types, timeout: timeout) {
            log("✓ \(step): „\(e.label)“")
            e.tap()
            usleep(600_000)
            return true
        }
        if optional { log("– \(step): nicht da, übersprungen"); return false }
        dump(step, app: app)
        XCTFail("Nicht gefunden: \(step) \(labels)")
        return false
    }

    func search(_ text: String, step: String) {
        let field = sc.searchFields.firstMatch.exists ? sc.searchFields.firstMatch : sc.textFields.firstMatch
        guard field.waitForExistence(timeout: 5) else { dump(step); XCTFail("Kein Suchfeld: \(step)"); return }
        field.tap()
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
        log("✓ \(step): gesucht nach „\(text)“")
        usleep(900_000)
    }

    /// Option mit Häkchen (z. B. „Wird geschlossen“) auf an/aus stellen
    func setChecked(_ label: String, _ on: Bool) {
        guard let e = find([label], types: [.cell, .button, .staticText], timeout: 4) else { dump(label); XCTFail("Nicht gefunden: \(label)"); return }
        let checked = e.isSelected || (e.value as? String) == "1"
            || e.images.matching(NSPredicate(format: "identifier CONTAINS[c] 'checkmark' OR label CONTAINS[c] 'Häkchen' OR label CONTAINS[c] 'checkmark'")).count > 0
        log("\(label): \(checked ? "an" : "aus") → soll \(on ? "an" : "aus")")
        if checked != on { e.tap(); usleep(500_000) }
    }

    /// Datenschutz-Abfragen („Immer erlauben“) wegtippen, egal ob in Kurzbefehle oder vom System
    func allowPrompts(rounds: Int = 4) {
        for _ in 0..<rounds {
            var any = false
            for app in [sc, springboard] {
                if tap(["Immer erlauben", "Always Allow", "Erlauben", "Allow", "Zulassen"], step: "Erlaubnis", in: app,
                       types: [.button], timeout: 1.5, optional: true) { any = true }
            }
            if !any { return }
        }
    }

    // MARK: Ablauf

    func testCreateNotesAutomation() throws {
        sc.terminate()
        sc.activate()
        XCTAssertTrue(sc.wait(for: .runningForeground, timeout: 15))
        sleep(2)
        for _ in 0..<3 { tap(["Fortfahren", "Weiter", "Continue", "Nicht jetzt", "Später", "OK"], step: "Hinweis schließen", types: [.button], timeout: 1.2, optional: true) }

        tap(["Automation", "Automationen", "Automations"], step: "Reiter Automation", types: [.button, .cell, .staticText])
        sleep(1)

        // Schon vorhanden? Dann nichts doppelt anlegen.
        let existing = sc.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Notizen' AND label CONTAINS[c] 'geschlossen'")).firstMatch
        if existing.waitForExistence(timeout: 2) {
            log("FERTIG: Eine Automation „Notizen wird geschlossen“ gibt es schon, nichts geändert.")
            dump("Schon vorhanden")
            return
        }
        dump("Automationen")

        tap(["Neue Automation", "Automation erstellen", "Persönliche Automation erstellen", "Hinzufügen", "Add", "Neu"], step: "Neue Automation", types: [.button, .cell])
        sleep(1)
        if find(["App"], types: [.cell, .button, .staticText], timeout: 2) == nil { sc.swipeUp(); sleep(1) }
        tap(["App"], step: "Auslöser „App“", types: [.cell, .button, .staticText])
        sleep(1)

        // App „Notizen“ wählen
        tap(["Auswählen", "App auswählen", "Choose", "Apps"], step: "App auswählen", types: [.button, .cell, .staticText])
        sleep(1)
        if sc.searchFields.firstMatch.exists { search("Notizen", step: "App suchen") }
        tap(["Notizen", "Notes"], step: "App Notizen", types: [.cell, .staticText, .button])
        tap(["Fertig", "Done"], step: "App bestätigen", types: [.button], timeout: 3, optional: true)
        sleep(1)

        // nur „Wird geschlossen“
        setChecked("Wird geschlossen", true)
        setChecked("Wird geöffnet", false)
        tap(["Sofort ausführen", "Run Immediately"], step: "Sofort ausführen", types: [.cell, .button, .staticText], timeout: 4, optional: true)
        let notify = sc.switches.matching(NSPredicate(format: "label CONTAINS[c] 'benachrichtigen' OR label CONTAINS[c] 'Notify'")).firstMatch
        if notify.exists, (notify.value as? String) == "1" { notify.tap(); log("✓ Bei Ausführung benachrichtigen: aus") }
        dump("Auslöser fertig")
        tap(["Weiter", "Next"], step: "Weiter", types: [.button], timeout: 4, optional: true)
        sleep(1)

        // Neuer leerer Kurzbefehl mit zwei Aktionen
        tap(["Neuer leerer Kurzbefehl", "Neuer Kurzbefehl", "New Blank Shortcut", "Leerer Kurzbefehl"], step: "Neuer leerer Kurzbefehl", types: [.button, .cell, .staticText])
        sleep(1)
        search("Notizen suchen", step: "Aktion suchen")
        tap(["Notizen suchen", "Find Notes"], step: "Aktion Notizen suchen", types: [.cell, .button, .staticText])
        sleep(1)
        dump("Notizen suchen eingefügt")

        // Neueste zuerst, höchstens 5 (sonst kommen bei vielen Notizen alle auf einmal)
        if tap(["Sortieren nach", "Sort by"], step: "Sortieren nach", types: [.button, .staticText, .cell], timeout: 3, optional: true) {
            tap(["Änderungsdatum", "Zuletzt bearbeitet", "Last Modified Date", "Modification Date"], step: "Änderungsdatum", types: [.cell, .button, .staticText], timeout: 3, optional: true)
            tap(["Neueste zuerst", "Latest First"], step: "Neueste zuerst", types: [.cell, .button, .staticText], timeout: 2, optional: true)
        }
        let limit = sc.switches.matching(NSPredicate(format: "label CONTAINS[c] 'Limit' OR label CONTAINS[c] 'Begrenzen'")).firstMatch
        if limit.exists, (limit.value as? String) != "1" { limit.tap(); log("✓ Limit an (Standard: 5)") }

        // Aktion „Notizen an Erinna“ (verbindet sich von selbst mit „Notizen suchen“)
        tap(["Nach Apps und Aktionen suchen", "Aktion hinzufügen", "Suchen", "Search"], step: "Weitere Aktion", types: [.searchField, .textField, .button], timeout: 3, optional: true)
        search("Notizen an Erinna", step: "Aktion suchen")
        tap(["Notizen an Erinna"], step: "Aktion Notizen an Erinna", types: [.cell, .button, .staticText])
        sleep(1)
        dump("Beide Aktionen")

        tap(["Fertig", "Done"], step: "Speichern", types: [.button])
        sleep(2)
        let created = sc.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Notizen' AND label CONTAINS[c] 'geschlossen'")).firstMatch
        if created.waitForExistence(timeout: 4) {
            log("FERTIG: Automation „Notizen wird geschlossen“ angelegt.")
        } else {
            dump("Nach dem Speichern")
            XCTFail("Automation nach dem Speichern nicht gefunden")
        }
    }

    /// Einmal Notizen öffnen und wieder verlassen, damit die Automation läuft und alle Erlaubnis-Fragen kommen.
    /// Schreibt nichts in Notizen und listet nichts aus der Notizen-App auf.
    func testRunNotesAutomationOnce() throws {
        let notes = XCUIApplication(bundleIdentifier: "com.apple.mobilenotes")
        notes.activate()
        XCTAssertTrue(notes.wait(for: .runningForeground, timeout: 10))
        sleep(2)
        XCUIDevice.shared.press(.home)
        sleep(4)
        allowPrompts(rounds: 6)
        sleep(4)
        allowPrompts(rounds: 3)
        log("FERTIG: Notizen einmal geöffnet und geschlossen.")
    }
}
