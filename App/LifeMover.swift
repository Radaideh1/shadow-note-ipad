import Foundation
import Observation
import ShadowCore

/// Turns this iPad's first Life records over to the ones every version shares (see `LifeMove` in ShadowCore).
/// With a server it waits until everything there has arrived once since the app started: before that, a day of the PC
/// would look missing here and be written over. The old records stay as a copy.
@Observable
@MainActor
final class LifeMover {
    /// old records are here and the server was not reached yet: they are only shown
    private(set) var waiting = false
    /// days of the old journal that are not pages yet
    private(set) var journalLeft = 0

    /// What the old records will become, while `waiting`.
    @ObservationIgnored private(set) var preview: [String: [String: JSON]] = [:]
    @ObservationIgnored var caughtUp = false
    /// old records that are done with (or cannot be read): not looked at again
    @ObservationIgnored private var settled: Set<String> = []
    @ObservationIgnored private var previewOf: Set<String>?
    @ObservationIgnored private var movingJournal = false
    /// waiting for the files of their pictures
    @ObservationIgnored private var asked: Set<String> = []

    func run(_ model: LibraryModel) {
        guard let library = model.library else { return }
        let new = library.store.docIds().filter { LifeMove.isOld($0) && !settled.contains($0) }
        guard !new.isEmpty else { finish(); return }
        var planner: Set<String> = [], journal: [String] = []
        for id in new {
            guard let raw = library.doc(id)?.raw, !LifeMove.isMoved(raw) else { settled.insert(id); continue }
            if id.hasPrefix(LifeMove.journalPrefix) { journal.append(id) } else { planner.insert(id) }
        }
        if journalLeft != journal.count { journalLeft = journal.count }
        let today = LifeDates.wall
        if model.syncOn && !caughtUp {
            if planner.isEmpty { finish(); return }
            // (shown from memory, and made again only when other old records arrived)
            if previewOf != planner {
                let m = LifeMove(old: library.oldLife(), existing: { library.doc($0)?.raw }, today: today, zone: LifeDates.zone)
                preview = Dictionary(m.records.map { ($0.id, $0.raw) }, uniquingKeysWith: { _, b in b })
                previewOf = planner
            }
            if !waiting { waiting = true }
            return
        }
        finish()
        if !planner.isEmpty {
            do {
                if try library.moveLife(today: today, zone: LifeDates.zone) { model.pageSaved() }
                // (what could not be read is left as it is)
                settled.formUnion(planner)
            } catch {
                model.problem = "Your old Life records could not be turned over: \(error.localizedDescription)"
            }
        }
        if !journal.isEmpty { move(journal, library, model) }
    }

    private func finish() {
        if waiting { waiting = false }
        preview = [:]
        previewOf = nil
    }

    /// One day at a time, with a breath between them: pictures are made smaller and written into the pages.
    private func move(_ ids: [String], _ library: Library, _ model: LibraryModel) {
        guard !movingJournal else { return }
        movingJournal = true
        Task {
            var missing: Set<String> = [], changed = false
            for id in ids.sorted() {
                await Task.yield()
                do {
                    let files = try library.moveJournal(id, picture: { file in
                        library.store.fileURL(id: file).flatMap { try? Data(contentsOf: $0) }.flatMap { PictureMaker.record($0) }
                    }, height: { html, width in
                        Double(BoxLayout(HTML.parts(html), width: CGFloat(width), look: BoxLook(light: false)).height)
                    })
                    if files.isEmpty {
                        settled.insert(id)
                        changed = true
                    } else { missing.formUnion(files) }
                } catch {
                    model.problem = "A day of the old journal could not become a page: \(error.localizedDescription)"
                    break
                }
            }
            movingJournal = false
            journalLeft = ids.filter { !settled.contains($0) }.count
            let wanted = missing.subtracting(asked)
            if !wanted.isEmpty { asked.formUnion(wanted); model.want(files: Array(wanted)) }
            if changed { model.didSaveLocally() }
        }
    }
}
