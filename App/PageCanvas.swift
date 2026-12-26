import SwiftUI
import UIKit
import PencilKit
import ShadowCore

// MARK: - look

enum PageTheme {
    /// a page with no colour of its own (follows the chosen look)
    static var paper: UIColor { UIColor(rgb: ThemeStore.shared.palette.paper) }
    /// around the board
    static var desk: UIColor { UIColor(rgb: ThemeStore.shared.palette.desk) }
    static let inkOnDark = InkConvert.color(hex: "#f2f2f2")!
    static let inkOnLight = InkConvert.color(hex: "#191919")!
    static let guide = UIColor(red: 212 / 255, green: 167 / 255, blue: 44 / 255, alpha: 1)
}

/// What the page needs to know about the tool in your hand.
struct ToolSetup: Equatable {
    var tool: PenTool
    var pen: PenDef
    var pointEraser: Bool
    var scribble: Bool
    var shape: InkShapes.Shape
}

/// The ink colour for "auto" (the paper's own ink); safe to use off the main thread.
enum PageInk {
    static func auto(for paper: [String: JSON], themeLight: Bool) -> UIColor {
        if let bg = paper["bg"]?.string, InkConvert.color(hex: bg) != nil { return Paper.lightness(bg) > 0.5 ? PageTheme.inkOnLight : PageTheme.inkOnDark }
        // no page colour: the look's own page (white in Light)
        return themeLight ? PageTheme.inkOnLight : PageTheme.inkOnDark
    }
}

// MARK: - SwiftUI wrapper

struct PageCanvas: UIViewRepresentable {
    let pageId: String
    let isPDF: Bool
    let library: Library
    let setup: ToolSetup
    let fingerDraws: Bool
    let ruler: Bool
    let reading: Bool
    let revision: Int
    let editor: Editor
    let onSaved: () -> Void
    let title: String
    let created: Double
    let onTitle: (String) -> Void
    /// 0 = left (or the only page), 1 = right in split view
    var side = 0
    let state: PageState
    /// something the lists show was saved (your templates)
    var onLibraryChanged: (() -> Void)? = nil

    func makeUIView(context: Context) -> PageCanvasHost {
        let h = PageCanvasHost(frame: .zero)
        h.side = side
        h.editor = editor
        h.state = state
        state.host = h
        editor.register(h)
        return h
    }

    func updateUIView(_ h: PageCanvasHost, context: Context) {
        h.editor = editor
        h.state = state
        state.host = h
        h.onSaved = onSaved
        h.onLibraryChanged = onLibraryChanged
        h.onTitle = onTitle
        Perf.count("page updates")
        h.setHead(title: title, created: created)
        h.apply(setup)
        h.setFingerDraws(fingerDraws)
        h.setReading(reading)
        h.setRuler(ruler)
        // heavy work (reading the page, building the drawing) happens just after SwiftUI's update, never inside it
        let id = pageId, pdf = isPDF, lib = library, rev = revision
        DispatchQueue.main.async {
            h.load(pageId: id, isPDF: pdf, library: lib)
            h.reloadIfChanged(revision: rev)
        }
    }

    static func dismantleUIView(_ h: PageCanvasHost, coordinator: ()) {
        h.endTextEdit()
        h.saveNow(wait: true)
        h.editor?.unregister(h)
    }
}

// MARK: - the canvas

/// PencilKit's canvas without its own editing menu: the app's lasso and Type do cut, copy and paste.
final class QuietCanvasView: PKCanvasView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { false }
}

/// PencilKit canvas over the page. On top of PencilKit it adds shapes, hold-to-straighten, scribble-to-erase,
/// the tool wheel (hold the pen still), a short ruler that lines snap to, and erase-all.
/// Ink is saved a moment after you stop writing, when you leave the page and when the app goes to the background.
final class PageCanvasHost: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
    let canvas: PKCanvasView = QuietCanvasView()
    let paper = PaperView()
    let ruler = RulerView()

    private(set) var pageId: String?
    private var library: Library?
    var doc: Doc?
    private var geometry: PageGeometry?
    /// turns the drawing into saved strokes in the background, one save after another
    private let inkSaver = InkSaver()
    var auto: UIColor = PageTheme.inkOnDark
    var setup: ToolSetup?
    var reading = false
    private var fingerDraws = false
    private var loading = false
    private var dirty = false
    private var needsViewReset = false
    private var lastRevision = -1
    private var saveWork: DispatchWorkItem?
    /// the drawing as it was after the last change we saw (to find the stroke just made)
    var lastDrawing = PKDrawing() { didSet { lastStrokeCount = nil } }
    /// `lastDrawing.strokes.count`, when known (set right after `lastDrawing` in the change handler)
    var lastStrokeCount: Int?
    /// a small dot made while the tool wheel opened is taken away until this time
    private var wheelGuardUntil = Date.distantPast
    private var wheel: ToolWheel?

    private lazy var wheelPress: HoldStillRecognizer = {
        let g = HoldStillRecognizer(target: self, action: #selector(wheelPressed(_:)))
        // the CI simulator can pause between touching and moving; tests hold longer on purpose
        if ProcessInfo.processInfo.arguments.contains("-uitest") { g.duration = 1.0 }
        g.delegate = self
        return g
    }()

    // the lasso (see InkSelection.swift)
    var inkSelection: InkSelection?
    /// where the selected ink is while it is being dragged
    var liveFrame: SelectionFrame?
    var inkLift: InkLiftView?
    /// the selected ink is off the page and its picture follows the finger (`lastDrawing` is the whole page)
    var inkLifted = false
    var liftToken = 0
    var lassoPoints: [CGPoint] = []
    var lassoLine: CAShapeLayer?
    lazy var inkBox: PictureSelectionView = {
        let v = PictureSelectionView()
        v.kind = .ink
        v.accessibilityIdentifier = "inkSelection"
        v.frame = self.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.isHidden = true
        v.colours = { [weak self] in
            var seen = Set<String>()
            return ((self?.editor?.pens.map(\.color) ?? []) + ColourName.usual).filter { seen.insert($0.lowercased()).inserted }
        }
        v.onAction = { [weak self] a in self?.inkAction(a) }
        v.onDrag = { [weak self] kind, a, b, state in self?.inkDragged(kind, from: a, to: b, state: state) }
        v.onPinch = { [weak self] k, turn, move, state in self?.inkPinched(k, turn: turn, move: move, state: state) }
        self.addSubview(v)
        return v
    }()
    private lazy var lassoPan: UIPanGestureRecognizer = {
        let g = UIPanGestureRecognizer(target: self, action: #selector(lassoPanned(_:)))
        g.maximumNumberOfTouches = 1
        g.delegate = self
        return g
    }()
    /// the page's own Paste menu
    lazy var pageMenu = UIEditMenuInteraction(delegate: self)
    var menuSpot = CGPoint.zero
    /// this touch was a press-and-hold (the wheel or the menu came): lifting it is not a tap
    private var pressHandled = false

    private lazy var shapePan: UIPanGestureRecognizer = {
        let g = UIPanGestureRecognizer(target: self, action: #selector(shapePanned(_:)))
        g.maximumNumberOfTouches = 1
        g.delegate = self
        return g
    }()
    private lazy var rulerPan: UIPanGestureRecognizer = {
        let g = UIPanGestureRecognizer(target: self, action: #selector(rulerPanned(_:)))
        g.maximumNumberOfTouches = 1
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        g.delegate = self
        return g
    }()
    private lazy var rulerTurn: UIRotationGestureRecognizer = {
        let g = UIRotationGestureRecognizer(target: self, action: #selector(rulerTurned(_:)))
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        g.delegate = self
        return g
    }()
    private lazy var hlPreview: InkPreviewRecognizer = {
        let g = InkPreviewRecognizer()
        g.delegate = self
        g.onPoints = { [weak self] pts, ended in self?.highlightMoved(pts, ended: ended) }
        return g
    }()
    private lazy var titleTap: UITapGestureRecognizer = {
        let g = UITapGestureRecognizer(target: self, action: #selector(titleTapped(_:)))
        g.cancelsTouchesInView = false
        g.delegate = self
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        return g
    }()
    /// a tap on a picture or template chooses it (a finger, or the pen with the lasso)
    private lazy var pictureTap: UITapGestureRecognizer = {
        let g = UITapGestureRecognizer(target: self, action: #selector(pictureTapped(_:)))
        g.cancelsTouchesInView = false
        g.delegate = self
        return g
    }()
    private let selectionBox = PictureSelectionView()
    /// what VoiceOver and the tests see as the page
    private let a11y = UIView()
    private(set) var selectedPicture: String?
    /// the text box or link pin chosen with Type
    private(set) var selectedBlock: String?
    private var blockStart: CGRect?
    private var liveBlock: CGRect?
    private lazy var blockBox: PictureSelectionView = {
        let v = PictureSelectionView()
        v.frame = self.bounds
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.isHidden = true
        v.onAction = { [weak self] a in self?.blockAction(a) }
        v.onDrag = { [weak self] kind, a, b, state in self?.blockDragged(kind, from: a, to: b, state: state) }
        v.onTap = { [weak self] p in self?.blockBoxTapped(at: p) }
        self.addSubview(v)
        return v
    }()
    private var pictureStart: PictureBox?
    private var livePicture: PictureBox?
    private var pickView: TemplatePickView?
    /// the frame and buttons of the picture selected in a text
    private var textPictureBox: PictureSelectionView?
    /// what follows the finger while such a picture is moved, and the line that shows where it goes
    private var pictureGhost: UIImageView?
    private var dropLine: UIView?
    private var ghostStart = CGRect.zero
    private var pictureTouchIsPencil = false
    private var headTitle = ""
    private var headCreated: Double = 0
    var onTitle: ((String) -> Void)?
    private var highlightSignature: Int?
    private var previewRound = 0
    var lastStrokeAt = Date.distantPast
    // writing with a pen (see PenInk.swift)
    var liveInk: LiveInkLayer?
    /// finished lines still shown until PencilKit has drawn them
    var fadingInk: [LiveInkLayer] = []
    private lazy var penInk: PenRecognizer = {
        let g = PenRecognizer()
        g.delegate = self
        g.zoom = { [weak self] in self?.canvas.zoomScale ?? 1 }
        g.onBegin = { [weak self] in self?.penBegan() }
        g.onMove = { [weak self] pts, soon in self?.penMoved(pts, soon: soon) }
        g.onEnd = { [weak self] pts in self?.penEnded(pts) }
        g.onCancel = { [weak self] in self?.penCancelled() }
        return g
    }()
    private var rotatingRuler = false
    private var shapeStart: CGPoint?
    private var scrollBeforeShapes: [NSNumber]?
    private var shapePreview: CAShapeLayer?

    // text boxes: tap one with a finger to type in it (Home has the formatting)
    private var textBox: BoxEditor?
    private var editingBlock: String?
    /// where the box being edited is, in page units (its height follows the text)
    private var editingFrame: CGRect?
    /// the direction chosen with Ctrl+Shift for the next text box
    private var nextDirection: String?
    private var keyboardTop: CGFloat?

    var onSaved: (() -> Void)?
    var onLibraryChanged: (() -> Void)?
    weak var editor: Editor?
    /// this page's PDF pill, pages panel and title box
    weak var state: PageState?
    /// 0 = left (or the only page), 1 = right
    var side = 0
    /// the ribbon works on this page (with two pages, the one touched last)
    var isActive: Bool { editor?.host === self }

    /// Any touch on this page makes it the one the ribbon works on.
    private lazy var touchWatch: InkPreviewRecognizer = {
        let g = InkPreviewRecognizer()
        g.delegate = self
        g.onPoints = { [weak self] pts, ended in
            guard let self, pts.count == 1, !ended else { return }
            self.pressHandled = false
            self.quietPencilKit()
            self.editor?.activate(self)
        }
        return g
    }()

    /// Show this page's paper and zoom in the ribbon (when it becomes the active page).
    func showStateInEditor() {
        guard let editor else { return }
        editor.paper = doc?.paper ?? [:]
        editor.zoomPercent = Int((canvas.zoomScale * 100).rounded())
    }

    /// zoom and position per page, for this session
    private static var viewState: [String: (zoom: CGFloat, offset: CGPoint)] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PageTheme.desk
        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .pencilOnly
        // ink colours exactly as saved, no automatic dark-mode change
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.bouncesZoom = true
        canvas.alwaysBounceVertical = true
        canvas.alwaysBounceHorizontal = true
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4
        canvas.frame = bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(canvas)

        paper.layer.anchorPoint = .zero
        paper.isUserInteractionEnabled = false
        canvas.insertSubview(paper, at: 0)

        paper.pdf.onChange = { [weak self] in self?.updatePDFStatus() }

        canvas.addGestureRecognizer(wheelPress)
        canvas.addGestureRecognizer(touchWatch)
        canvas.addGestureRecognizer(hlPreview)
        canvas.addGestureRecognizer(penInk)
        penInk.isEnabled = false
        canvas.addGestureRecognizer(titleTap)
        canvas.addGestureRecognizer(pictureTap)
        canvas.addGestureRecognizer(shapePan)
        shapePan.isEnabled = false
        canvas.addGestureRecognizer(lassoPan)
        lassoPan.isEnabled = false
        addInteraction(pageMenu)
        updateTouchTypes()

        selectionBox.frame = bounds
        selectionBox.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        selectionBox.isHidden = true
        addSubview(selectionBox)
        selectionBox.onAction = { [weak self] a in self?.pictureAction(a) }
        selectionBox.onDrag = { [weak self] kind, a, b, state in self?.pictureDragged(kind, from: a, to: b, state: state) }
        selectionBox.onPinch = { [weak self] k, turn, move, state in self?.picturePinched(k, turn: turn, move: move, state: state) }

        ruler.isHidden = true
        addSubview(ruler)
        addGestureRecognizer(rulerPan)
        addGestureRecognizer(rulerTurn)

        addInteraction(UIDropInteraction(delegate: self))

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResign), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardHidden(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)

        // the page is one element for VoiceOver (and the tests); the picture buttons and the template box sit
        // beside it, so they can be reached too
        a11y.frame = bounds
        a11y.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        a11y.isUserInteractionEnabled = false
        a11y.isAccessibilityElement = true
        a11y.accessibilityIdentifier = "pageCanvas"
        a11y.accessibilityLabel = "Page"
        insertSubview(a11y, aboveSubview: canvas)
        if Self.uiTest { addStallMeter() }
        canvas.accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func appWillResign() { dropLift(); endTextEdit(); saveNow(wait: true) }

    /// Undo goes back up to 200 steps on the open page (and starts again on each page), so it can't grow forever.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        canvas.undoManager?.levelsOfUndo = 200
        quietPencilKit()
    }

    // MARK: loading

    /// Bumped for every page opened: a page that finishes reading after you went on to another is dropped.
    private var loadToken = 0

    /// Open a page. The file is read and the ink is built in the background (a busy page takes a moment),
    /// then it is shown; until then the page takes no input, so nothing can be written to the wrong page.
    func load(pageId: String, isPDF: Bool, library: Library) {
        guard pageId != self.pageId else { return }
        endTextEdit()
        deselectInk()
        dropFadingInk()
        // the page you leave is saved now, completely
        saveNow(wait: true)
        self.pageId = pageId
        self.library = library
        doc = nil
        dirty = false
        canvas.isUserInteractionEnabled = false
        read(pageId, isPDF: isPDF, library: library, keepView: false)
    }

    /// Read the page and make it ready (ink, highlighters, pictures) in the background, then show it.
    private func read(_ id: String, isPDF: Bool, library: Library, keepView: Bool) {
        Perf.count(keepView ? "open: read again" : "open: read")
        loadToken += 1
        let token = loadToken
        let cached = library.cachedDoc(id)
        let store = library.store, device = library.device
        let themeLight = PageTheme.paper.lightness > 0.5
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let start = CACurrentMediaTime()
            let d = TextPictures.opened(cached ?? store.loadDoc(id: id) ?? Doc(id: id, device: device))
            let prepared = PreparedPage(d, auto: PageInk.auto(for: d.paper, themeLight: themeLight))
            Perf.note("open: read and prepare (background)", ms: (CACurrentMediaTime() - start) * 1000)
            DispatchQueue.main.async {
                guard let self, self.loadToken == token, self.pageId == id else { return }
                // a newer copy arrived, but you wrote here meanwhile: yours stays (and is sent)
                if keepView && (self.dirty || self.inkSaver.busy || self.textBox != nil || self.inkSelection != nil) { return }
                Perf.measure("open: show") { self.show(d, isPDF: isPDF, keepView: keepView, prepared: prepared) }
            }
        }
    }

    /// Something arrived from the server: show it, unless you are in the middle of writing here.
    /// Asking costs nothing: the library knows when each page last changed without reading it.
    func reloadIfChanged(revision: Int) {
        guard revision != lastRevision, textBox == nil, inkSelection == nil, doc != nil else { return }
        lastRevision = revision
        guard let id = pageId, let library, let cur = doc else { return }
        if let stamp = library.docStamp(id), stamp != cur.updatedAt, !dirty, !inkSaver.busy {
            read(id, isPDF: geometry?.isPDF ?? false, library: library, keepView: true)
        } else if paper.pdf.filesArrived(library.store), let g = geometry {
            // a PDF this page shows has just come from the server
            paper.build(doc: cur, geometry: g, store: library.store)
        }
    }

    private func show(_ d: Doc, isPDF: Bool, keepView: Bool, prepared: PreparedPage) {
        guard let library else { return }
        canvas.isUserInteractionEnabled = true
        doc = d
        let g = PageGeometry(doc: d, isPDFPage: isPDF)
        geometry = g
        auto = Self.autoInk(for: d.paper)
        Perf.measure("open: paper") { paper.build(doc: d, geometry: g, store: library.store) }
        if isActive { editor?.paper = d.paper }
        updateHead()
        pdfShown(reset: true)

        Perf.measure("open: ink") { setDrawingQuietly(prepared.loaded, count: prepared.strokeCount,
                                                      highlights: (prepared.highlightSignature, prepared.highlights)) }
        canvas.undoManager?.removeAllActions()
        dirty = false
        if let sel = selectedPicture, !d.images.contains(where: { $0["id"]?.string == sel }) || !keepView { deselectPicture() }
        if !keepView { endTemplatePick(); deselectBlock() }

        updateAccessibility()
        if keepView { fitContent(reset: false) } else { needsViewReset = true; setNeedsLayout() }
        DispatchQueue.main.async { [weak self] in self?.quietPencilKit() }
        // it changed again while it was being read: read the newest copy
        if let stamp = library.docStamp(d.id), stamp != d.updatedAt, !keepView {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pageId == d.id, !self.dirty, !self.inkSaver.busy, self.textBox == nil else { return }
                self.read(d.id, isPDF: isPDF, library: library, keepView: true)
            }
        }
    }

    /// Put a drawing on the canvas without counting it as your writing; re-applies the pen (its "auto" colour may change).
    /// `count` and `highlights`: already worked out in the background (opening a page), so they are not done here.
    private func setDrawingQuietly(_ loaded: InkConvert.Loaded, count: Int? = nil, highlights: (Int, [HighlightPath])? = nil) {
        deselectInk()
        loading = true
        inkSaver.reset(loaded.originals)
        canvas.drawing = loaded.drawing
        lastDrawing = loaded.drawing
        lastStrokeCount = count
        DispatchQueue.main.async { [weak self] in self?.loading = false }
        if let s = setup { setup = nil; apply(s) }
        if let h = highlights {
            highlightSignature = h.0
            paper.setHighlights(h.1, now: true)
        } else {
            refreshHighlights(force: true)
        }
    }

    static func autoInk(for paper: [String: JSON]) -> UIColor {
        PageInk.auto(for: paper, themeLight: PageTheme.paper.lightness > 0.5)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsViewReset, bounds.width > 10 {
            needsViewReset = false
            fitContent(reset: true)
        }
        if !ruler.isHidden { ruler.keepInside(bounds) }
        if let wheel { wheel.frame = bounds }
        if selectedPicture != nil { layoutSelection() }; if selectedBlock != nil { layoutBlockBox() }; if inkSelection != nil { layoutInkBox() }
        if textBox != nil { layoutTextBox() }
    }

    /// Size the scrollable area to the board and choose a sensible zoom.
    private func fitContent(reset: Bool) {
        guard let g = geometry, bounds.width > 10 else { return }
        let size = CGSize(width: g.width, height: g.height)
        let whole = min(bounds.width / size.width, bounds.height / size.height)
        canvas.minimumZoomScale = max(0.1, min(whole, 1))
        canvas.maximumZoomScale = 4

        var zoom = canvas.zoomScale
        var offset = canvas.contentOffset
        if reset {
            if let id = pageId, let saved = Self.viewState[id] {
                zoom = saved.zoom; offset = saved.offset
            } else if g.isPDF {
                zoom = bounds.width / size.width; offset = .zero
            } else {
                zoom = min(1.3, bounds.width / g.cellWidth); offset = .zero // one A4 page across
            }
        }
        zoom = min(max(zoom, canvas.minimumZoomScale), canvas.maximumZoomScale)
        canvas.setZoomScale(zoom, animated: false)
        canvas.contentSize = CGSize(width: size.width * zoom, height: size.height * zoom)
        paper.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        let maxX = max(0, canvas.contentSize.width - canvas.bounds.width)
        let maxY = max(0, canvas.contentSize.height - canvas.bounds.height)
        canvas.contentOffset = CGPoint(x: min(max(offset.x, 0), maxX), y: min(max(offset.y, 0), maxY))
        paper.setZoom(zoom, visible: visibleRect)
        let pct = Int((zoom * 100).rounded())
        if isActive, editor?.zoomPercent != pct { editor?.zoomPercent = pct }
        visibleChanged(settled: true)
    }

    // MARK: PDF pages

    private var lastVisibleUpdate: CFTimeInterval = 0
    private var trailingUpdate: DispatchWorkItem?
    private var jumpStart: CFTimeInterval = 0
    private var jumpTimed = false
    private var lastStatusPage = 0

    /// The part of the board on screen, in page units.
    var visibleRect: CGRect {
        let z = max(canvas.zoomScale, 0.01)
        return CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: canvas.bounds.width / z, height: canvas.bounds.height / z)
    }

    /// Tell the PDF pages what is on screen. While moving, at most every 50 ms (and once more after the last move).
    private func visibleChanged(settled: Bool) {
        guard !paper.pdf.pages.isEmpty, bounds.width > 10 else { return }
        let now = CACurrentMediaTime()
        trailingUpdate?.cancel(); trailingUpdate = nil
        if !settled && now - lastVisibleUpdate < 0.05 {
            let w = DispatchWorkItem { [weak self] in self?.visibleChanged(settled: false) }
            trailingUpdate = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: w)
            return
        }
        lastVisibleUpdate = now
        paper.pdf.update(visible: visibleRect, zoom: canvas.zoomScale, scale: window?.screen.scale ?? traitCollection.displayScale, settled: settled)
    }

    private static let uiTest = ProcessInfo.processInfo.arguments.contains("-uitest")

    /// For the tests (`-uitest` only): a tiny button in the bottom-left corner whose value is the longest
    /// main-thread stall so far ("stall N"); tapping it starts the count again.
    private func addStallMeter() {
        let b = UIButton(type: .custom)
        b.frame = CGRect(x: 0, y: bounds.height - 30, width: 30, height: 30)
        b.autoresizingMask = [.flexibleTopMargin, .flexibleRightMargin]
        b.backgroundColor = UIColor.red.withAlphaComponent(0.05)
        b.isAccessibilityElement = true
        b.accessibilityIdentifier = "stallMeter"
        b.accessibilityLabel = "Stall meter"
        b.addAction(UIAction { _ in HangWatch.reset() }, for: .touchUpInside)
        addSubview(b)
        // the longest time each heavy step took (see `Perf`); starts again with the stall count
        let perf = UIButton(type: .custom)
        perf.frame = CGRect(x: 30, y: bounds.height - 30, width: 30, height: 30)
        perf.autoresizingMask = [.flexibleTopMargin, .flexibleRightMargin]
        perf.backgroundColor = UIColor.blue.withAlphaComponent(0.05)
        perf.isAccessibilityElement = true
        perf.accessibilityIdentifier = "perfMeter"
        perf.accessibilityLabel = "Perf meter"
        addSubview(perf)
        b.addAction(UIAction { _ in Perf.reset() }, for: .touchUpInside)
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak b, weak perf] timer in
            guard let b else { timer.invalidate(); return }
            let v = "stall \(HangWatch.maxMs)"
            if b.accessibilityValue != v { b.accessibilityValue = v }
            let pv = Perf.summary
            if perf?.accessibilityValue != pv { perf?.accessibilityValue = pv }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    private func pdfShown(reset: Bool) {
        if reset && Self.uiTest { HangWatch.reset() }
        let refs = paper.pdf.refs
        if state?.pdfPages != refs { state?.pdfPages = refs }
        if refs.isEmpty, state?.showPages == true { state?.showPages = false }
        if reset { jumpStart = CACurrentMediaTime(); jumpTimed = false; lastStatusPage = 0 }
        updatePDFStatus()
    }

    /// The page number under the middle of the screen, and whether it is drawn (for the page pill and the tests).
    private func updatePDFStatus() {
        guard let state else { return }
        let pages = paper.pdf.pages
        guard !pages.isEmpty, let i = paper.pdf.pageIndex(atY: visibleRect.midY) else {
            if state.pdfPage != 0 { state.pdfPage = 0 }
            if !state.pdfStatus.isEmpty { state.pdfStatus = "" }
            return
        }
        let n = i + 1
        if state.pdfPage != n { state.pdfPage = n }
        if n != lastStatusPage { lastStatusPage = n }
        var status = "\(n): loading"
        if paper.pdf.isReady(i) {
            if !jumpTimed { jumpTimed = true; state.pdfReadyMs = Int((CACurrentMediaTime() - jumpStart) * 1000) }
            status = "\(n): \(pages[i].source.isEmpty ? "ready" : pages[i].source)"
        }
        if Self.uiTest { status += " · stall \(HangWatch.maxMs)" }
        if state.pdfStatus != status { state.pdfStatus = status }
    }

    /// Show PDF page `n` (1-based) from its top.
    func goToPDFPage(_ n: Int) {
        let pages = paper.pdf.pages
        guard !pages.isEmpty else { return }
        let p = pages[min(max(n, 1), pages.count) - 1]
        let z = canvas.zoomScale
        let maxX = max(0, canvas.contentSize.width - canvas.bounds.width)
        let maxY = max(0, canvas.contentSize.height - canvas.bounds.height)
        var x = canvas.contentOffset.x
        if p.rect.width * z <= canvas.bounds.width { x = min(max(p.rect.midX * z - canvas.bounds.width / 2, 0), maxX) }
        else if p.rect.minX * z > x + canvas.bounds.width || p.rect.maxX * z < x { x = min(max(p.rect.minX * z, 0), maxX) }
        let y = min(max((p.rect.minY - 12) * z, 0), maxY)
        jumpStart = CACurrentMediaTime(); jumpTimed = false
        if Self.uiTest { HangWatch.reset() }
        canvas.setContentOffset(CGPoint(x: x, y: y), animated: false)
        visibleChanged(settled: true)
        paper.sharpen(visible: visibleRect)
        remember()
        updatePDFStatus()
    }

    /// Put a PDF on this (ordinary) page where you are looking, like the web app's "PDF into this page".
    func insertPDF(fileId: String, name: String, pages: [[Double]]) {
        guard doc != nil, let library else { return }
        let ink = inkSinceSave()
        guard var d = doc else { return }
        if let ink { d.strokes = ink }
        let vis = visibleRect
        let cellW = geometry?.cellWidth ?? Paper.a4Width
        let w = min(794, max(320, cellW - 80))
        let entry = Library.pdfEntry(fileId: fileId, name: name, x: Double(max(0, vis.minX) + 40).rounded(), y: Double(max(0, vis.minY) + 40).rounded(), w: w, pages: pages)
        d.raw["pdfs"] = .array(d.pdfs + [entry])
        doc = d
        let g = PageGeometry(doc: d, isPDFPage: geometry?.isPDF ?? false)
        geometry = g
        paper.build(doc: d, geometry: g, store: library.store)
        fitContent(reset: false)
        pdfShown(reset: true)
        dirty = true
        saveNow()
    }

    // MARK: page title

    /// The title and date at the top of the page (like the web app). Tap it to type; Scribble works there too.
    func setHead(title: String, created: Double) {
        guard title != headTitle || created != headCreated || paper.head == nil else { return }
        headTitle = title
        headCreated = created
        updateHead()
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        return f
    }()

    /// the title stays where it is with A4 guides on: the guides are only a light help over the page
    private var titleOnA4: Bool { false }

    private func updateHead() {
        guard doc != nil else { return }
        let date = headCreated > 0 ? Self.dateFormat.string(from: Date(timeIntervalSince1970: headCreated / 1000)) : ""
        // while the box is open the title underneath is hidden (the box shows it)
        paper.head = PaperView.Head(title: titleEditing ? " " : headTitle, date: date, a4: titleOnA4)
    }

    /// The title tap only counts on the title, and then PencilKit's own tap (its edit menu, which takes the
    /// keyboard focus) waits for it and does not happen.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === titleTap {
            guard !reading, !titleEditing else { return false }
            let z = max(canvas.zoomScale, 0.01)
            let loc = g.location(in: canvas)
            return paper.titleRect.insetBy(dx: -6, dy: -8).contains(CGPoint(x: loc.x / z, y: loc.y / z))
        }
        if g === pictureTap {
            // pictures, templates, text and links are chosen with Type; with a pen, highlighter or eraser in hand
            // they stay put (a finger tap on a link pin still opens it)
            guard !reading, pickView == nil else { return false }
            if textBox != nil || setup?.tool == .type || setup?.tool == .lasso { return true }
            return !pictureTouchIsPencil && !fingerDraws && paper.pinAt(pagePoint(g.location(in: self))) != nil
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// PencilKit brings its own menu (Paste, Select All, Insert Space) when it takes a touch for a tap or a press.
    /// While writing it only gets in the way, and the app has its own lasso and Paste: so PencilKit's taps, presses
    /// and menus are switched off. It is asked again at every touch, because PencilKit switches them back on.
    private func quietPencilKit() {
        let ours: [UIGestureRecognizer] = [titleTap, pictureTap]
        func walk(_ v: UIView) {
            for r in v.gestureRecognizers ?? [] where r.isEnabled && r !== canvas.drawingGestureRecognizer && !ours.contains(where: { $0 === r }) {
                if r is UITapGestureRecognizer || (r is UILongPressGestureRecognizer && !String(describing: type(of: r)).contains("Knob")) {
                    r.isEnabled = false
                }
            }
            for i in v.interactions where i is UIEditMenuInteraction { v.removeInteraction(i) }
            for sub in v.subviews where !(sub is PaperView) { walk(sub) }
        }
        walk(canvas)
    }

    @objc private func titleTapped(_ g: UITapGestureRecognizer) {
        guard !reading, !titleEditing else { return }
        let z = max(canvas.zoomScale, 0.01)
        let loc = g.location(in: canvas)
        let p = CGPoint(x: loc.x / z, y: loc.y / z)
        let r = paper.titleRect.insetBy(dx: -6, dy: -8)
        NSLog("SNTitle: tap at page %.0f,%.0f zoom %.2f offset %.0f,%.0f hit %d", p.x, p.y, z, canvas.contentOffset.x, canvas.contentOffset.y, r.contains(p) ? 1 : 0)
        guard r.contains(p) else { return }
        // a dot the pen or finger just left on the title is taken away
        if Date().timeIntervalSince(lastStrokeAt) < 1.0, let last = canvas.drawing.strokes.last,
           last.renderBounds.width < 14, last.renderBounds.height < 14, r.intersects(last.renderBounds) {
            var strokes = canvas.drawing.strokes
            strokes.removeLast()
            loading = true
            canvas.drawing = PKDrawing(strokes: strokes)
            lastDrawing = canvas.drawing
            DispatchQueue.main.async { [weak self] in self?.loading = false }
            refreshHighlights()
        }
        beginTitleEdit()
    }

    private func beginTitleEdit() {
        let paperColour = doc?.paper["bg"]?.string.flatMap { InkConvert.color(hex: $0) } ?? PageTheme.paper
        titleEditing = true
        state?.titleRTL = nil
        state?.titleEdit = PageState.TitleEdit(frame: titleFrame(), fontSize: 28 * canvas.zoomScale, text: headTitle,
                                             paper: Color(uiColor: paperColour),
                                             ink: paperColour.lightness > 0.5 ? Color(rgb: 0x1d1d1f) : Color(rgb: 0xeeeef0))
        updateHead()
        NSLog("SNTitle: editing started")
    }

    private var titleEditing = false

    /// Where the title box goes on screen (this view's coordinates).
    private func titleFrame() -> CGRect {
        let z = canvas.zoomScale
        let r = paper.titleRect
        let o = canvas.contentOffset
        return CGRect(x: r.minX * z - o.x, y: r.minY * z - o.y, width: r.width * z, height: 40 * z)
    }

    /// Keep the title box over the title while scrolling and zooming.
    private func layoutTitleField() {
        guard titleEditing, var t = state?.titleEdit else { return }
        let f = titleFrame()
        guard f != t.frame else { return }
        t.frame = f
        t.fontSize = 28 * canvas.zoomScale
        state?.titleEdit = t
    }

    /// The title box closed (return, or tapping elsewhere).
    func finishTitleEdit(_ text: String) {
        guard titleEditing else { return }
        titleEditing = false
        state?.titleEdit = nil
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        NSLog("SNTitle: editing ended")
        if new != headTitle {
            headTitle = new
            Perf.count("title: renamed")
            onTitle?(new)
        }
        updateHead()
    }

    /// Starting to write on the page closes the title box.
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) { beganWriting() }

    func beganWriting() {
        if titleEditing { state?.titleDoneRequest += 1 }
        if selectedPicture != nil { deselectPicture() }
        deselectBlock()
        if textBox != nil { endTextEdit() }
    }

    // MARK: highlighter layer

    /// Draw the highlighter strokes in the highlight layer (one even layer, under the writing).
    /// `strokes`: the drawing's strokes when the caller already has them (reading them is O(n) each time).
    func refreshHighlights(force: Bool = false, strokes: [PKStroke]? = nil) {
        let marks = HighlightScan.markers(strokes ?? canvas.drawing.strokes)
        let sig = HighlightScan.signature(marks)
        guard force || sig != highlightSignature else {
            // no highlighter came or went: a preview left over (a stroke PencilKit dropped) goes
            paper.previewHighlight(nil, color: .clear, width: 1)
            return
        }
        highlightSignature = sig
        Perf.count("highlights: redrawn")
        paper.setHighlights(HighlightScan.paths(marks), now: force)
    }

    /// The highlighter stroke being drawn, shown right away in the same layer.
    private func highlightMoved(_ pts: [CGPoint], ended: Bool) {
        guard let s = setup, s.pen.highlighter, let first = pts.first else { return }
        let z = max(canvas.zoomScale, 0.01)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: first.x / z, y: first.y / z))
        for p in pts.dropFirst() { path.addLine(to: CGPoint(x: p.x / z, y: p.y / z)) }
        if pts.count == 1 { path.addLine(to: CGPoint(x: first.x / z + 0.1, y: first.y / z)) }
        paper.previewHighlight(path, color: color(s.pen.color), width: CGFloat(s.pen.width))
        previewRound += 1
        if ended {
            // normally the finished stroke replaces it; if PencilKit dropped the stroke, clear it anyway
            let round = previewRound
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, self.previewRound == round else { return }
                self.paper.previewHighlight(nil, color: .clear, width: 1)
            }
        }
    }

    // MARK: export

    /// A PDF of this page for sharing or printing (see `PageExporter`).
    func makeExport(options: PageExporter.Options, title: String, progress: (Int, Int) -> Void) async -> (url: URL?, cells: [ExportCell]) {
        Perf.measure("export: save first") { saveNow(wait: true) }
        guard let d = doc, let g = geometry, let library else { return (nil, []) }
        let cells = g.exportCells(doc: d)
        guard !cells.isEmpty else { return (nil, []) }
        guard let data = await PageExporter.pdf(doc: d, geometry: g, auto: auto, store: library.store, title: title,
                                                options: options, progress: progress) else { return (nil, cells) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-" + UUID().uuidString.prefix(8), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(PageExporter.fileName(title))
        // a PDF of many pages is megabytes: written in the background
        let written = await Task.detached(priority: .userInitiated) {
            Perf.measure("export: write file (background)") { (try? data.write(to: url, options: .atomic)) != nil }
        }.value
        return (written ? url : nil, cells)
    }

    // MARK: tools

    func apply(_ s: ToolSetup) {
        guard s != setup else { return }
        setup = s
        penInk.width = CGFloat(s.pen.width)
        switch s.tool {
        case .ink, .shape:
            // highlighters are drawn by the highlight layer; PencilKit keeps them almost invisible
            let c = color(s.pen.color)
            canvas.tool = PKInkingTool(s.pen.highlighter ? .marker : .pen,
                                       color: s.pen.highlighter ? c.withAlphaComponent(InkConvert.hiddenHighlightAlpha) : c,
                                       width: CGFloat(s.pen.width))
        case .eraser:
            canvas.tool = PKEraserTool(s.pointEraser ? .bitmap : .vector)
        case .lasso, .type:
            // the app's own lasso and Type: PencilKit draws nothing and has nothing to select
            canvas.tool = PKInkingTool(.pen, color: auto, width: 3)
        }
        // only Type and the lasso keep a picture, text box or link chosen
        if s.tool != .type && s.tool != .lasso { deselectPicture(); deselectBlock() }
        if s.tool != .lasso { deselectInk(); clearLasso() }
        updateGestures()
        updateTouchTypes()
    }

    func color(_ name: String) -> UIColor {
        name == "auto" ? auto : (InkConvert.color(hex: name) ?? auto)
    }

    func setFingerDraws(_ on: Bool) {
        let policy: PKCanvasViewDrawingPolicy = on ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
        let label = on ? "Page, finger drawing" : "Page"
        if a11y.accessibilityLabel != label { a11y.accessibilityLabel = label }
        guard on != fingerDraws else { return }
        fingerDraws = on
        updateTouchTypes()
        if scrollBeforeShapes != nil { canvas.panGestureRecognizer.minimumNumberOfTouches = on ? 2 : 1 }
    }

    func setReading(_ on: Bool) {
        guard on != reading else { return }
        reading = on
        updateGestures()
    }

    /// PencilKit draws ink; in Shape mode our own drag draws instead; nothing draws in reading mode.
    private func updateGestures() {
        let shapeMode = setup?.tool == .shape
        let lassoMode = setup?.tool == .lasso
        // pens are written by the app itself; PencilKit does the highlighters and the eraser
        let writes: Bool = { if case .ink? = setup?.tool { return !reading && setup?.pen.highlighter == false }; return false }()
        if !writes { penInk.cancel() }
        if penInk.isEnabled != writes { penInk.isEnabled = writes }
        let draws = !reading && !shapeMode && !lassoMode && !writes && setup?.tool != .type
        if canvas.drawingGestureRecognizer.isEnabled != draws { canvas.drawingGestureRecognizer.isEnabled = draws }
        let shapes = !reading && shapeMode
        if shapePan.isEnabled != shapes { shapePan.isEnabled = shapes }
        let lassos = !reading && lassoMode
        if lassoPan.isEnabled != lassos { lassoPan.isEnabled = lassos }
        // while writing, drawing shapes or a loop the pen never scrolls, and with finger drawing on, scrolling takes two fingers
        let pan = canvas.panGestureRecognizer
        if shapes || lassos || writes {
            if scrollBeforeShapes == nil { scrollBeforeShapes = pan.allowedTouchTypes }
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pan.minimumNumberOfTouches = fingerDraws ? 2 : 1
        } else if let saved = scrollBeforeShapes {
            pan.allowedTouchTypes = saved
            // finger drawing may have been switched meanwhile
            pan.minimumNumberOfTouches = draws && fingerDraws ? 2 : 1
            scrollBeforeShapes = nil
        }
        if wheelPress.isEnabled == reading { wheelPress.isEnabled = !reading }
        let highlighting = !reading && setup?.pen.highlighter == true && { if case .ink? = setup?.tool { return true }; return false }()
        if hlPreview.isEnabled != highlighting { hlPreview.isEnabled = highlighting }
        if titleTap.isEnabled == reading { titleTap.isEnabled = !reading }
    }

    private func updateTouchTypes() {
        var types = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        if fingerDraws { types.append(NSNumber(value: UITouch.TouchType.direct.rawValue)) }
        shapePan.allowedTouchTypes = types
        lassoPan.allowedTouchTypes = types
        hlPreview.allowedTouchTypes = types
        penInk.allowedTouchTypes = types
        // with Type, holding a finger (or the pen) on the page brings Paste
        let both = [NSNumber(value: UITouch.TouchType.pencil.rawValue), NSNumber(value: UITouch.TouchType.direct.rawValue)]
        wheelPress.allowedTouchTypes = setup?.tool == .type ? both : types
    }

    private func isRulerGesture(_ g: UIGestureRecognizer) -> Bool { g === rulerPan || g === rulerTurn }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if g === touchWatch || other === touchWatch || g === penInk || other === penInk { return true }
        if g === wheelPress || other === wheelPress || g === hlPreview || other === hlPreview || g === titleTap || other === titleTap { return true }
        if g === pictureTap || other === pictureTap { return true }
        return isRulerGesture(g) && isRulerGesture(other)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if isRulerGesture(g) { return ruler.contains(touch.location(in: self), in: self) }
        if g === pictureTap { pictureTouchIsPencil = touch.type == .pencil; return true }
        return true
    }

    /// Fingers on the ruler move it instead of scrolling the page.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        !ruler.isHidden && isRulerGesture(g) && (other === canvas.panGestureRecognizer || other === canvas.pinchGestureRecognizer)
    }

    @objc private func rulerPanned(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        if g.state == .began {
            // starting on the round handle turns the ruler; anywhere else moves it
            let t = g.translation(in: self)
            rotatingRuler = ruler.isOnHandle(CGPoint(x: p.x - t.x, y: p.y - t.y), in: self)
        }
        if rotatingRuler {
            ruler.aim(at: p, in: self, ended: g.state == .ended)
            if g.state == .ended || g.state == .cancelled { rotatingRuler = false }
            return
        }
        ruler.move(by: g.translation(in: self))
        g.setTranslation(.zero, in: self)
        if g.state == .ended { ruler.keepInside(bounds) }
    }

    @objc private func rulerTurned(_ g: UIRotationGestureRecognizer) {
        ruler.turn(by: g.rotation, ended: g.state == .ended)
        g.rotation = 0
    }

    func undo() { if let b = textBox { b.undo() } else { deselectInk(); canvas.undoManager?.undo() } }
    func redo() { if let b = textBox { b.redo() } else { deselectInk(); canvas.undoManager?.redo() } }

    /// Double-tap on the Apple Pencil: eraser and back.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard let editor else { return }
        if editor.tool == .eraser { editor.select(.ink(editor.currentPen.id)) } else { editor.select(.eraser) }
    }

    // MARK: changes we make to the drawing

    /// Swap the drawing for another one, with undo and redo.
    func replaceDrawing(_ new: PKDrawing, undoTo old: PKDrawing, name: String) {
        deselectInk()
        if let um = canvas.undoManager {
            um.registerUndo(withTarget: self) { host in host.replaceDrawing(old, undoTo: new, name: name) }
            um.setActionName(name)
        }
        lastDrawing = new
        canvas.drawing = new
    }

    func eraseAll() {
        guard !canvas.drawing.strokes.isEmpty else { return }
        replaceDrawing(PKDrawing(), undoTo: canvas.drawing, name: "Erase all")
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        // a drawing the app put there itself (a page opened, a dot taken away): whoever did it sets the rest
        if loading || inkLifted { return }
        Perf.measure("ink: stroke handled") { drawingChanged() }
    }

    private func drawingChanged() {
        let before = lastDrawing
        let now = canvas.drawing
        // the stroke lists are read once here: each read builds an array of every stroke on the page
        let strokes = now.strokes
        let beforeCount = lastStrokeCount ?? before.strokes.count
        lastDrawing = now
        lastStrokeCount = strokes.count
        refreshHighlights(strokes: strokes)
        if strokes.count > beforeCount { lastStrokeAt = Date() }
        if strokes.count == beforeCount + 1, let stroke = strokes.last,
           afterNewStroke(stroke, before: before) {
            return // the drawing was replaced, which reports the change again
        }
        markChanged(strokeCount: strokes.count)
    }

    /// Straighten, snap to the ruler, scribble out or drop a stray dot. True when it replaced the drawing.
    func afterNewStroke(_ stroke: PKStroke, before: PKDrawing) -> Bool {
        let pts = points(of: stroke)
        guard pts.count >= 2 else { return false }

        // a dot left behind while the tool wheel opened
        if Date() < wheelGuardUntil {
            let b = InkShapes.bounds(pts)
            if b.maxX - b.minX < 12 && b.maxY - b.minY < 12 {
                loading = true
                canvas.drawing = before
                lastDrawing = before
                DispatchQueue.main.async { [weak self] in self?.loading = false }
                refreshHighlights()
                return true
            }
        }

        let isMarker = stroke.ink.inkType == .marker

        // scribble over ink to erase it
        if !isMarker, setup?.scribble == true, setup?.tool != .shape, InkShapes.isScribble(pts) {
            let hit = InkShapes.covered(by: pts, strokes: before.strokes.map { points(of: $0) })
            if !hit.isEmpty {
                let gone = Set(hit)
                let kept = before.strokes.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
                replaceDrawing(PKDrawing(strokes: kept), undoTo: before, name: "Scribble out")
                return true
            }
        }

        // the ruler: a line that starts by its edge becomes straight along it
        if !ruler.isHidden, let line = snapToRuler(pts, width: Double(medianWidth(stroke))) {
            replaceDrawing(PKDrawing(strokes: before.strokes + [straightStroke(line, like: stroke)]), undoTo: before, name: "Ruler line")
            return true
        }

        // hold the pen still at the end of a line and it becomes straight
        if InkShapes.heldStillAtEnd(pts) {
            replaceDrawing(PKDrawing(strokes: before.strokes + [straightStroke(InkShapes.straight(pts), like: stroke)]), undoTo: before, name: "Straight line")
            return true
        }
        return false
    }

    /// The stroke's points in page units, with their times.
    func points(of s: PKStroke) -> [InkShapes.P] {
        s.path.map { p in
            let l = p.location.applying(s.transform)
            return InkShapes.P(Double(l.x), Double(l.y), p.timeOffset)
        }
    }

    func medianWidth(_ s: PKStroke) -> CGFloat { InkConvert.medianWidth(s) }

    private func makeStroke(_ line: [InkShapes.P], ink: PKInk, width: CGFloat) -> PKStroke {
        let size = InkConvert.pointSize(width, marker: ink.inkType == .marker)
        let pts = line.enumerated().map { i, p in
            PKStrokePoint(location: CGPoint(x: p.x, y: p.y), timeOffset: TimeInterval(i) * 0.01, size: CGSize(width: size, height: size),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: pts, creationDate: Date()), transform: .identity, mask: nil)
    }

    private func straightStroke(_ line: [InkShapes.P], like s: PKStroke) -> PKStroke {
        makeStroke(line, ink: s.ink, width: medianWidth(s))
    }

    // MARK: shapes

    @objc private func shapePanned(_ g: UIPanGestureRecognizer) {
        let z = max(canvas.zoomScale, 0.01)
        let loc = g.location(in: canvas)
        let p = CGPoint(x: loc.x / z, y: loc.y / z)
        switch g.state {
        case .began:
            let t = g.translation(in: canvas)
            shapeStart = CGPoint(x: (loc.x - t.x) / z, y: (loc.y - t.y) / z)
            updatePreview(to: p)
        case .changed:
            updatePreview(to: p)
        case .ended:
            commitShape(to: p)
        default:
            clearPreview()
        }
    }

    private func shapeLines(to p: CGPoint) -> [[InkShapes.P]] {
        guard let a = shapeStart, let s = setup else { return [] }
        return InkShapes.shape(s.shape, from: InkShapes.P(Double(a.x), Double(a.y)), to: InkShapes.P(Double(p.x), Double(p.y)), width: s.pen.width)
    }

    private func updatePreview(to p: CGPoint) {
        guard let s = setup else { return }
        let layer: CAShapeLayer
        if let l = shapePreview { layer = l } else {
            layer = CAShapeLayer()
            layer.fillColor = nil
            layer.lineCap = .round
            layer.lineJoin = .round
            paper.layer.addSublayer(layer)
            shapePreview = layer
        }
        layer.strokeColor = color(s.pen.color).withAlphaComponent(s.pen.highlighter ? 0.45 : 1).cgColor
        layer.lineWidth = CGFloat(s.pen.width)
        let path = CGMutablePath()
        for line in shapeLines(to: p) {
            guard let f = line.first else { continue }
            path.move(to: CGPoint(x: f.x, y: f.y))
            for q in line.dropFirst() { path.addLine(to: CGPoint(x: q.x, y: q.y)) }
        }
        layer.path = path
    }

    private func clearPreview() {
        shapePreview?.removeFromSuperlayer()
        shapePreview = nil
        shapeStart = nil
    }

    private func commitShape(to p: CGPoint) {
        defer { clearPreview() }
        guard let s = setup, let a = shapeStart, hypot(p.x - a.x, p.y - a.y) > 3 else { return }
        let c = color(s.pen.color)
        let ink = PKInk(s.pen.highlighter ? .marker : .pen, color: s.pen.highlighter ? c.withAlphaComponent(InkConvert.hiddenHighlightAlpha) : c)
        let made = shapeLines(to: p).map { makeStroke($0, ink: ink, width: CGFloat(s.pen.width)) }
        let before = canvas.drawing
        replaceDrawing(PKDrawing(strokes: before.strokes + made), undoTo: before, name: "Shape")
    }

    // MARK: tool wheel

    @objc private func wheelPressed(_ g: HoldStillRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            guard !reading, let editor else { return }
            pressHandled = true
            if setup?.tool == .type { pressedWithType(at: p); return }
            // stop the stroke (or shape) that just began under the pen
            wheelGuardUntil = Date().addingTimeInterval(1.2)
            canvas.drawingGestureRecognizer.isEnabled = false
            shapePan.isEnabled = false
            lassoPan.isEnabled = false
            penInk.cancel()
            penInk.isEnabled = false
            clearPreview()
            clearLasso()
            paper.clearHighlightPreview()
            updateGestures()
            openWheel(at: p, editor: editor)
        case .changed:
            wheel?.track(p)
        case .ended:
            wheel?.release(at: p)
        default:
            break
        }
    }

    private func openWheel(at p: CGPoint, editor: Editor) {
        wheel?.removeFromSuperview()
        var items: [ToolWheel.Item] = editor.pens.prefix(6).map { pen in
            ToolWheel.Item(tool: .ink(pen.id), label: editor.name(of: pen), color: color(pen.color), highlighter: pen.highlighter, symbol: nil)
        }
        items.append(ToolWheel.Item(tool: .eraser, label: "Eraser", color: nil, highlighter: false, symbol: "eraser"))
        items.append(ToolWheel.Item(tool: .lasso, label: "Lasso", color: nil, highlighter: false, symbol: "lasso"))
        let current: PenTool = editor.tool == .shape ? .ink(editor.currentPen.id) : editor.tool
        let pen = editor.currentPen
        let sizes = PenSizes.of(highlighter: pen.highlighter)
        // ink in the page's own colour can be dark, and the wheel is dark too
        let shown = color(pen.color)
        let w = ToolWheel(frame: bounds, center: p, items: items, current: current,
                          sizeColor: shown.lightness < 0.35 ? UIColor(white: 0.92, alpha: 1) : shown, highlighter: pen.highlighter,
                          currentSize: sizes.firstIndex(of: PenSizes.nearest(pen.width, in: sizes)) ?? 0)
        w.onPick = { [weak self] t, size in
            if let editor = self?.editor {
                let chosen = self?.hasInkSelection == true
                if let size {
                    if !chosen, case .ink(let id)? = t { editor.setSize(size, pen: id) } else { editor.setSize(size, pen: nil) }
                }
                if let t { editor.pickFromWheel(t) }
            }
            self?.wheel?.removeFromSuperview()
            self?.wheel = nil
        }
        addSubview(w)
        wheel = w
    }

    // MARK: ruler

    func setRuler(_ on: Bool) {
        guard on == ruler.isHidden else { return }
        ruler.isHidden = !on
        if on {
            ruler.keepInside(bounds)
            bringSubviewToFront(ruler)
            if let wheel { bringSubviewToFront(wheel) }
        }
    }

    /// A stroke that starts within reach of the ruler's edge, as a straight line along that edge (page units).
    private func snapToRuler(_ pts: [InkShapes.P], width: Double) -> [InkShapes.P]? {
        let z = Double(max(canvas.zoomScale, 0.01))
        func page(_ q: CGPoint) -> InkShapes.P {
            let c = convert(q, to: canvas) // includes the scroll position
            return InkShapes.P(Double(c.x) / z, Double(c.y) / z)
        }
        for edge in ruler.edges(in: self) {
            if let line = InkShapes.snap(pts, edge: page(edge.0), page(edge.1), reach: 24 / z, offset: width / 2 + 1 / z) {
                return line
            }
        }
        return nil
    }

    // MARK: zoom, paper, pictures

    func zoom(by factor: CGFloat) {
        let z = min(max(canvas.zoomScale * factor, canvas.minimumZoomScale), canvas.maximumZoomScale)
        canvas.setZoomScale(z, animated: true)
    }

    /// One A4 page (or the PDF) across the screen.
    func fitWidth() {
        guard let g = geometry, bounds.width > 10 else { return }
        let target = g.isPDF ? bounds.width / CGFloat(g.width) : bounds.width / CGFloat(g.cellWidth)
        canvas.setZoomScale(min(max(target, canvas.minimumZoomScale), canvas.maximumZoomScale), animated: true)
    }

    /// Change one paper setting (rule lines, colour, A4 guides, direction, page colour) and save.
    func setPaper(_ key: String, _ value: JSON) {
        guard doc != nil, let library else { return }
        let oldAuto = auto
        let ink = inkSinceSave()
        guard var d = doc else { return }
        if let ink { d.strokes = ink }
        var p = d.paper
        p[key] = value
        // what came with the page from OneNote gives way to what is chosen here
        if key == "rule" { p.removeValue(forKey: "gap") }
        if key == "color" { p.removeValue(forKey: "line") }
        d.raw["paper"] = .object(p)
        doc = d
        let g = PageGeometry(doc: d, isPDFPage: geometry?.isPDF ?? false)
        geometry = g
        auto = Self.autoInk(for: p)
        paper.build(doc: d, geometry: g, store: library.store)
        if isActive { editor?.paper = p }
        updateHead()
        pdfShown(reset: false)
        if auto != oldAuto {
            // ink in the paper's colour follows the new page colour (`d.strokes` is the ink as it is now)
            setDrawingQuietly(InkConvert.drawing(from: d.strokes, auto: auto))
        }
        fitContent(reset: false)
        dirty = true
        saveNow()
    }

    /// Put a picture in the middle of what you are looking at, or where you pasted it.
    func insertPicture(_ data: Data, at spot: CGPoint? = nil) {
        guard doc != nil, !reading, let record = PictureMaker.record(data) else { return }
        // while you type it goes where the cursor is
        if spot == nil, let b = textBox {
            b.putPicture(record)
            b.words.becomeFirstResponder()
            return
        }
        addPicture(record, at: spot)
    }

    /// A new picture on the page by itself.
    private func addPicture(_ record: JSON, at spot: CGPoint?) {
        guard let d = doc, var item = record.object, let pid = record["id"]?.string else { return }
        let size = CGSize(width: record["w"]?.double ?? 100, height: record["h"]?.double ?? 100)
        let z = max(canvas.zoomScale, 0.01)
        let visible = CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: canvas.bounds.width / z, height: canvas.bounds.height / z)
        let w = min(520, size.width, visible.width * 0.6)
        let h = w * size.height / size.width
        let mid = spot ?? CGPoint(x: visible.midX, y: visible.midY)
        item["x"] = .number(Double(max(0, mid.x - w / 2).rounded()))
        item["y"] = .number(Double(max(0, mid.y - h / 2).rounded()))
        item["w"] = .number(Double(w.rounded()))
        item["h"] = .number(Double(h.rounded()))
        item["back"] = false
        let old = d.images
        setImages(old + [.object(item)], undoTo: old, name: "Add picture")
        saveNow()
        // ready to move: Type is the tool for pictures
        editor?.select(.type)
        selectPicture(pid)
    }

    // MARK: saving

    private func markChanged(strokeCount: Int? = nil) {
        dirty = true
        updateAccessibility(strokeCount: strokeCount)
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    /// Save the page. The ink is turned into saved strokes in the background and the file is written in the
    /// background, so writing never waits for it. `wait`: finish everything now (leaving the page, the app going
    /// away, export).
    func saveNow(wait: Bool = false) {
        saveWork?.cancel(); saveWork = nil
        guard dirty, let library, let id = pageId, doc != nil else {
            if wait { inkSaver.finish() }
            return
        }
        dirty = false
        let drawing = pageDrawing
        if wait {
            let strokes = Perf.measure("save: now") { inkSaver.convertNow(drawing, auto: auto) }
            finishSave(strokes, pageId: id, library: library)
        } else {
            Perf.measure("save: start") {
                inkSaver.convert(drawing, auto: auto) { [weak self] strokes in
                    Perf.measure("save: finish") { self?.finishSave(strokes, pageId: id, library: library) }
                }
            }
        }
    }

    /// The ink written since the page was last saved, as saved strokes (nil: the page already has all of it).
    /// For the few changes that work out the page's size again, which follows the ink.
    /// The page's ink, also while some of it follows the finger.
    private var pageDrawing: PKDrawing { inkLifted ? lastDrawing : canvas.drawing }

    private func inkSinceSave() -> [Stroke]? {
        guard dirty || inkSaver.busy else { return nil }
        return inkSaver.convertNow(pageDrawing, auto: auto)
    }

    /// The ink is ready: put it into the page as it is now (pictures and text may have changed meanwhile) and write it.
    private func finishSave(_ strokes: [Stroke], pageId id: String, library: Library) {
        guard var d = (doc?.id == id ? doc : library.doc(id)) else { return }
        d.strokes = strokes
        // the file is written in the background; iOS is asked for time to finish if the app is closing
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        let saved = library.saveLocalInBackground(d) { [weak self] ok in
            if !ok, self?.pageId == id { self?.dirty = true }
            self?.onSaved?()
            UIApplication.shared.endBackgroundTask(task)
        }
        if doc?.id == id { doc = saved }
        updateAccessibility()
    }

    /// For VoiceOver and the automatic tests: how many strokes the page has.
    private func updateAccessibility(strokeCount: Int? = nil) {
        let pics = doc?.images.count ?? 0
        let n = strokeCount ?? lastStrokeCount ?? canvas.drawing.strokes.count
        a11y.accessibilityValue = "\(n) strokes" + (pics > 0 ? ", \(pics) picture\(pics == 1 ? "" : "s")" : "")
    }

    // MARK: zoom and scroll

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        // the text box is a scroll view too: only the page counts here
        guard scrollView === canvas else { return }
        dropFadingInk()
        paper.transform = CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        layoutTitleField()
        layoutTextBox()
        if selectedPicture != nil { layoutSelection() }; if selectedBlock != nil { layoutBlockBox() }; if inkSelection != nil { layoutInkBox() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === canvas else { return }
        layoutTitleField()
        layoutTextBox()
        if selectedPicture != nil { layoutSelection() }; if selectedBlock != nil { layoutBlockBox() }; if inkSelection != nil { layoutInkBox() }
        guard !paper.pdf.pages.isEmpty else { return }
        visibleChanged(settled: false)
        updatePDFStatus()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        guard scrollView === canvas else { return }
        Perf.measure("zoom: sharpen") { paper.setZoom(scale, visible: visibleRect) }
        layoutTextBox(sharpen: true)
        // the ribbon's zoom number changes when the pinch ends (changing it every frame redrew the ribbon)
        let pct = Int((scale * 100).rounded())
        if isActive, editor?.zoomPercent != pct { editor?.zoomPercent = pct }
        visibleChanged(settled: true)
        remember()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { guard scrollView === canvas else { return }; scrollSettled() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        guard scrollView === canvas else { return }
        if !decelerate { scrollSettled() }
    }
    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) { scrollSettled() }

    /// Scrolling stopped: PDF pages and text that came into view are drawn sharply.
    private func scrollSettled() {
        visibleChanged(settled: true)
        paper.sharpen(visible: visibleRect)
        remember()
    }

    private func remember() {
        guard let id = pageId else { return }
        Self.viewState[id] = (canvas.zoomScale, canvas.contentOffset)
    }
}

// MARK: - pictures and templates: choose, move, resize, turn, lock, delete (with undo), place, make your own

extension PageCanvasHost {
    /// A point on screen (this view) on the page, in page units.
    func pagePoint(_ p: CGPoint) -> CGPoint {
        let z = max(canvas.zoomScale, 0.01), o = canvas.contentOffset
        return CGPoint(x: (p.x + o.x) / z, y: (p.y + o.y) / z)
    }

    func screenPoint(_ x: Double, _ y: Double) -> CGPoint {
        let z = canvas.zoomScale, o = canvas.contentOffset
        return CGPoint(x: CGFloat(x) * z - o.x, y: CGFloat(y) * z - o.y)
    }

    private func picture(_ id: String) -> JSON? { doc?.images.first { $0["id"]?.string == id && TextPictures.box($0) == nil } }

    /// The picture on top at this page point.
    func pictureAt(_ p: CGPoint) -> String? {
        doc?.images.reversed().first { TextPictures.box($0) == nil && PictureBox($0).contains(Double(p.x), Double(p.y), slop: 2) }?["id"]?.string
    }

    @objc fileprivate func pictureTapped(_ g: UITapGestureRecognizer) {
        guard !reading, g.state == .ended, !pressHandled else { return }
        let loc = g.location(in: self)
        let p = pagePoint(loc)
        if textBox != nil {
            if let f = editingFrame, f.insetBy(dx: -6, dy: -6).contains(p) { return }
            endTextEdit()
        }
        if setup?.tool == .lasso {
            if !paper.titleRect.contains(p) { lassoTapped(loc) }
            return
        }
        guard setup?.tool == .type else {
            if !pictureTouchIsPencil, let id = paper.pinAt(p) { openPin(id) }
            return
        }
        // text and links are drawn over pictures; a tap on text puts the cursor there
        if let id = paper.blockAt(p) {
            if paper.isPin(id) || blockLocked(id) { selectBlock(id) } else { editBlock(id, tapAt: loc) }
            return
        }
        if let id = pictureAt(p) { selectPicture(id); return }
        // the first tap outside a chosen thing lets it go; a tap on an empty place starts typing there
        if selectedPicture != nil || selectedBlock != nil { deselectPicture(); deselectBlock(); return }
        if !paper.titleRect.insetBy(dx: -6, dy: -8).contains(p) { typeHere(p, html: nil) }
    }

    /// Type, press and hold: choose the text or picture there, or the Paste menu on an empty place.
    private func pressedWithType(at loc: CGPoint) {
        let p = pagePoint(loc)
        if textBox != nil {
            if let f = editingFrame, f.insetBy(dx: -6, dy: -6).contains(p) { return }
            endTextEdit()
        }
        if let id = paper.blockAt(p) { selectBlock(id) } else if let id = pictureAt(p) { selectPicture(id) } else {
            deselectPicture(); deselectBlock()
            showPageMenu(at: loc)
        }
    }

    func selectPicture(_ id: String) {
        deselectBlock()
        selectedPicture = id
        livePicture = nil
        selectionBox.isHidden = false
        bringSubviewToFront(selectionBox)
        if !ruler.isHidden { bringSubviewToFront(ruler) }
        layoutSelection()
        editor?.activate(self)
        updateAccessibility()
    }

    func deselectPicture() {
        guard selectedPicture != nil || !selectionBox.isHidden else { return }
        selectedPicture = nil
        livePicture = nil
        pictureStart = nil
        selectionBox.isHidden = true
    }

    private func layoutSelection() {
        guard let id = selectedPicture, let o = picture(id) else { deselectPicture(); return }
        let b = livePicture ?? PictureBox(o)
        let z = Double(max(canvas.zoomScale, 0.01))
        let knob = b.rotateHandle(distance: 32 / z)
        selectionBox.frame = bounds
        selectionBox.show(corners: b.corners.map { screenPoint($0.0, $0.1) }, knob: screenPoint(knob.0, knob.1),
                          locked: o["lock"]?.truthy == true)
    }

    private func pictureDragged(_ kind: PictureSelectionView.Drag, from a: CGPoint, to b: CGPoint, state: UIGestureRecognizer.State) {
        guard let id = selectedPicture, let o = picture(id), o["lock"]?.truthy != true else { return }
        if state == .began { pictureStart = PictureBox(o) }
        guard let s = pictureStart else { return }
        switch state {
        case .began, .changed, .ended:
            let p0 = pagePoint(a), p = pagePoint(b)
            let nb: PictureBox
            switch kind {
            case .move: nb = s.moved(dx: Double(p.x - p0.x), dy: Double(p.y - p0.y))
            case .corner(let c): nb = s.resized(corner: c, from: (Double(p0.x), Double(p0.y)), to: (Double(p.x), Double(p.y)))
            case .rotate: nb = s.rotated(from: (Double(p0.x), Double(p0.y)), to: (Double(p.x), Double(p.y)))
            }
            livePicture = nb
            paper.showPicture(id, at: nb)
            layoutSelection()
            if state == .ended {
                pictureStart = nil
                livePicture = nil
                if nb != s {
                    let name = kind == .move ? "Move picture" : kind == .rotate ? "Turn picture" : "Resize picture"
                    changePicture(id, name: name, rebuild: false) { nb.apply(to: $0) }
                }
            }
        default:
            pictureStart = nil
            livePicture = nil
            paper.showPicture(id, at: s)
            layoutSelection()
        }
    }

    private func picturePinched(_ k: CGFloat, turn: CGFloat, move: CGPoint, state: UIGestureRecognizer.State) {
        guard let id = selectedPicture, let o = picture(id), o["lock"]?.truthy != true else { return }
        if state == .began { pictureStart = PictureBox(o); return }
        guard let s = pictureStart else { return }
        let z = Double(max(canvas.zoomScale, 0.01))
        let nb = s.pinched(scale: Double(k), turn: Double(turn), dx: Double(move.x) / z, dy: Double(move.y) / z)
        livePicture = nb
        paper.showPicture(id, at: nb)
        layoutSelection()
        if state == .ended {
            pictureStart = nil
            livePicture = nil
            if nb != s { changePicture(id, name: "Resize picture", rebuild: false) { nb.apply(to: $0) } }
        }
    }

    private func pictureAction(_ a: PictureSelectionView.Action) {
        guard let id = selectedPicture, let d = doc else { return }
        switch a {
        case .done: deselectPicture()
        case .intoText: pictureIntoText(id)
        case .copy: if let o = picture(id) { copyPart(o, image: true) }
        case .cut:
            if let o = picture(id) { copyPart(o, image: true) }
            deselectPicture()
            setImages(d.images.filter { $0["id"]?.string != id }, undoTo: d.images, name: "Cut")
        case .delete:
            let old = d.images
            deselectPicture()
            setImages(old.filter { $0["id"]?.string != id }, undoTo: old, name: "Delete picture")
            editor?.notice = "Picture deleted — Undo brings it back"
        case .lock, .unlock:
            changePicture(id, name: a == .lock ? "Lock picture" : "Unlock picture") { o in
                var m = o.object ?? [:]
                if a == .lock { m["lock"] = 1 } else { m.removeValue(forKey: "lock") }
                return .object(m)
            }
            editor?.notice = a == .lock ? "Locked — it will not move by accident" : "Unlocked"
        case .rotateLeft, .rotateRight, .straighten:
            changePicture(id, name: "Turn picture") { o in
                let b = PictureBox(o)
                let nb = a == .straighten ? b.turned(by: -b.r) : b.turned(by: a == .rotateLeft ? -90 : 90)
                return nb.apply(to: o)
            }
        default: break
        }
    }

    private func changePicture(_ id: String, name: String, rebuild: Bool = true, _ f: (JSON) -> JSON) {
        guard let d = doc else { return }
        let old = d.images
        setImages(old.map { $0["id"]?.string == id ? f($0) : $0 }, undoTo: old, name: name, rebuild: rebuild)
    }

    /// The page's pictures and templates, with undo and redo (on the same Undo as the ink).
    func setImages(_ images: [JSON], undoTo old: [JSON], name: String, rebuild: Bool = true) {
        guard var d = doc else { return }
        if let um = canvas.undoManager {
            um.registerUndo(withTarget: self) { h in h.setImages(old, undoTo: images, name: name) }
            um.setActionName(name)
        }
        d.raw["images"] = .array(images)
        doc = d
        if rebuild { paper.rebuildImages(d) }
        if let sel = selectedPicture {
            if picture(sel) != nil { layoutSelection() } else { deselectPicture() }
        }
        markChanged()
    }

    /// Put a template in the middle of what you are looking at (like the web app).
    func insertTemplate(src: String, w: Double, h: Double, keep: Bool) {
        guard let d = doc, !reading else { return }
        let v = visibleRect
        let p = Templates.place(w: w, h: h, visible: (Double(v.minX), Double(v.minY), Double(v.width), Double(v.height)), existing: d.images)
        let tid = newId()
        var o: [String: JSON] = ["id": .string(tid), "x": .number(p.x), "y": .number(p.y), "w": .number(p.w), "h": .number(p.h),
                                 "r": 0, "src": .string(src), "tpl": 1]
        if keep { o["keep"] = 1 }
        setImages(d.images + [.object(o)], undoTo: d.images, name: "Add template")
        saveNow()
        editor?.select(.type)
        selectPicture(tid)
    }

    // MARK: making your own template

    func startTemplatePick() {
        guard pickView == nil, doc != nil else { return }
        deselectPicture()
        let v = TemplatePickView(frame: bounds)
        v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        v.onCancel = { [weak self] in self?.endTemplatePick() }
        v.onBox = { [weak self] r in self?.makeTemplate(from: r) }
        addSubview(v)
        pickView = v
        editor?.activate(self)
    }

    func endTemplatePick() {
        pickView?.removeFromSuperview()
        pickView = nil
    }

    private func makeTemplate(from r: CGRect) {
        guard let d = doc, let library else { return }
        let a = pagePoint(r.origin), b = pagePoint(CGPoint(x: r.maxX, y: r.maxY))
        let box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        // ink mostly inside the box, pictures and text whose middle is inside it
        let strokes = inkSaver.convertNow(pageDrawing, auto: auto).filter { s in
            let n = s.pointCount
            guard n > 0 else { return false }
            var inside = 0
            for i in 0..<n where box.contains(CGPoint(x: s.points[i * 3], y: s.points[i * 3 + 1])) { inside += 1 }
            return Double(inside) >= Double(n) * 0.6
        }
        let images = d.images.filter { box.contains(CGPoint(x: PictureBox($0).cx, y: PictureBox($0).cy)) }
        let texts = paper.textParts.filter { box.contains(CGPoint(x: $0.x + $0.w / 2, y: $0.y + $0.h / 2)) }
        guard let made = Templates.make(strokes: strokes, images: images, texts: texts) else {
            pickView?.clearBox()
            pickView?.flash("Nothing inside — draw the box around some writing")
            return
        }
        let alert = UIAlertController(title: "Name this template", message: nil, preferredStyle: .alert)
        alert.addTextField { f in f.placeholder = "My template"; f.autocapitalizationType = .sentences; f.accessibilityLabel = "Template name" }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.pickView?.clearBox() })
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            var lib = library.doc(Templates.libraryId) ?? Doc(id: Templates.libraryId, device: library.device)
            _ = Templates.addMine(made, name: alert?.textFields?.first?.text ?? "", to: &lib)
            try? library.saveLocal(lib)
            self.onLibraryChanged?()
            self.endTemplatePick()
            self.editor?.notice = "Saved to My templates — Insert › Templates"
        })
        var top = window?.rootViewController
        while let p = top?.presentedViewController { top = p }
        top?.present(alert, animated: true)
    }
}


// MARK: - text boxes: type, format (Home tab), lists, to-dos, links

extension PageCanvasHost {
    private var lightText: Bool { paper.isLightPage }

    /// Open a text box for typing (`id` nil: a new box). `made`: it has words already that are not on the page yet.
    private func beginTextEdit(id: String?, html: String, frame: CGRect, tapAt: CGPoint?, made: Bool = false) {
        endTextEdit()
        guard doc != nil, !reading else { return }
        if titleEditing { state?.titleDoneRequest += 1 } // it would keep the keyboard
        deselectPicture()
        deselectBlock()
        // what is pasted goes in as a change, so Undo takes it out again
        let b = BoxEditor(html: made ? "" : html, width: frame.width, look: look(of: id), direction: id == nil ? nextDirection : nil)
        nextDirection = nil
        b.pageId = pageId
        b.onSize = { [weak self, weak b] in
            guard let self, let b, self.textBox === b, var f = self.editingFrame else { return }
            f.size = b.bounds.size
            self.editingFrame = f
            self.layoutTextBox()
        }
        b.onState = { [weak self] in self?.updateTextState(); self?.layoutTextPicture() }
        b.onCaret = { [weak self] in self?.keepCaretVisible() }
        b.onNotice = { [weak self] in self?.editor?.notice = $0 }
        b.onEquation = { [weak self] in self?.editor?.equation = $0 }
        b.onScroll = { [weak self] in self?.scrollOverText($0) }
        b.painting = { [weak self] in self?.editor?.painting == true }
        b.onPainted = { [weak self] in self?.editor?.painting = false }
        b.onPageStep = { [weak self] back in
            guard let self else { return }
            self.endTextEdit()
            if back { self.canvas.undoManager?.undo() } else { self.canvas.undoManager?.redo() }
        }
        b.onPasteElse = { [weak self] in self?.pasteAnything(at: nil) }

        textBox = b
        editingBlock = id ?? newId()
        editingFrame = CGRect(origin: frame.origin, size: b.bounds.size)
        paper.hideBlock(id)
        insertSubview(b, aboveSubview: a11y)
        layoutTextBox(sharpen: true)
        b.words.becomeFirstResponder()
        if made { b.fill(html: html) } else if let tapAt {
            let p = b.convert(tapAt, from: self)
            b.go(b.layout.spot(at: p), .at(p))
            if let x = b.picture(at: p) { b.pick(x.id) }
        }
        editor?.activate(self)
        updateTextState()
    }

    /// Close the box you are typing in and keep what you wrote (with Undo).
    func endTextEdit() {
        guard let b = textBox, let id = editingBlock else { return }
        let changed = b.changed
        let html = changed ? b.finish() : ""
        let frame = editingFrame
        textBox = nil
        editingBlock = nil
        editingFrame = nil
        b.words.delegate = nil
        b.words.resignFirstResponder()
        b.removeFromSuperview()
        textPictureBox?.isHidden = true
        endPictureDrag()
        paper.hideBlock(nil)
        if isActive, editor?.text.editing == true { editor?.text = TextState() }
        if editor?.painting == true { editor?.painting = false }
        guard changed, let d = doc else { return }
        let old = d.blocks
        var new = old
        if let i = old.firstIndex(where: { $0["id"]?.string == id }) {
            if html.isEmpty {
                new.remove(at: i)
            } else {
                var m = old[i].object ?? [:]
                m["html"] = .string(html)
                // a box with a table can have become wider
                if let f = frame, abs(max(60, m["w"]?.double ?? 300) - Double(f.width)) > 0.6 { m["w"] = .number(Double(f.width.rounded())) }
                new[i] = .object(m)
            }
        } else if !html.isEmpty, let f = frame {
            new.append(.object(["id": .string(id), "x": .number(Double(f.minX.rounded())), "y": .number(Double(f.minY.rounded())),
                                "w": .number(Double(f.width.rounded())), "html": .string(html)]))
        }
        guard new != old else { return }
        let name = new.count < old.count ? "Delete text" : new.count > old.count ? "Add text" : "Typing"
        setBlocks(new, undoTo: old, name: name)
        saveNow()
    }

    /// A finger dragged up or down over the box you type in scrolls the page under it.
    private func scrollOverText(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        let most = max(0, canvas.contentSize.height - canvas.bounds.height)
        func to(_ y: CGFloat) -> CGPoint { CGPoint(x: canvas.contentOffset.x, y: min(max(0, y), most)) }
        switch g.state {
        case .changed: canvas.setContentOffset(to(canvas.contentOffset.y - d.y), animated: false)
        case .ended:
            let v = g.velocity(in: self).y
            if abs(v) > 300 { canvas.setContentOffset(to(canvas.contentOffset.y - v * 0.25), animated: true) }
            visibleChanged(settled: true)
        default: break
        }
    }

    /// The page's text boxes, with undo and redo (on the same Undo as the ink).
    func setBlocks(_ blocks: [JSON], undoTo old: [JSON], name: String) {
        guard let d = doc else { return }
        // the pictures in the texts come and go with them
        let images = TextPictures.synced(d.images, blocks: blocks) { TextPictureStore.record($0) }
        setPage(PageParts(blocks: blocks, images: images), undoTo: PageParts(blocks: old, images: d.images), name: name)
    }

    struct PageParts { var blocks: [JSON], images: [JSON] }

    /// Text boxes and pictures changed together: one step.
    func setPage(_ new: PageParts, undoTo old: PageParts, name: String) {
        guard var d = doc else { return }
        if let um = canvas.undoManager {
            um.registerUndo(withTarget: self) { h in
                h.endTextEdit()
                h.setPage(old, undoTo: new, name: name)
            }
            um.setActionName(name)
        }
        let blocks = new.blocks
        d.raw["blocks"] = .array(blocks)
        d.raw["images"] = .array(new.images)
        defer {
            if let sel = selectedBlock {
                if blocks.contains(where: { $0["id"]?.string == sel }) { layoutBlockBox() } else { deselectBlock() }
            }
        }
        paper.rebuildText(d)
        // versions that do not know `in` show a picture of the text at the same place
        d.raw["images"] = .array(TextPictures.placed(new.images, at: paper.textPictures))
        doc = d
        if new.images != old.images { paper.rebuildImages(d) }
        if let sel = selectedPicture { if picture(sel) != nil { layoutSelection() } else { deselectPicture() } }
        markChanged()
    }

    /// A new, empty text box in the middle of what you see (or one with this HTML in it).
    func insertTextBox(html: String?) {
        guard doc != nil, !reading else { return }
        endTextEdit()
        let v = visibleRect
        let w = min(520, max(200, v.width * 0.7))
        let x = max(8, v.midX - w / 2)
        let y = v.minY + max(20, v.height * 0.28)
        beginTextEdit(id: nil, html: html ?? "", frame: CGRect(x: x, y: y, width: w, height: 28), tapAt: nil, made: html != nil)
    }

    /// A cursor at this place on the page, ready to type (with `html` already in the box: pasted words).
    func typeHere(_ p: CGPoint, html: String?) {
        guard doc != nil, !reading else { return }
        let right = max(visibleRect.maxX, p.x + 1)
        let w = min(520, max(200, right - p.x - 16))
        beginTextEdit(id: nil, html: html ?? "", frame: CGRect(x: max(4, p.x), y: max(4, p.y - 14), width: w, height: 28), tapAt: nil, made: html != nil)
    }

    /// Type this where the cursor is (or in a new box).
    func insertText(_ s: String) {
        guard let b = textBox else { insertTextBox(html: "<div dir=\"auto\">" + RichText.escape(s) + "</div>"); return }
        b.insert(words: s)
    }

    /// A link to a page (or to one line on it), like the web app's link chips.
    func insertLink(page: String, block: String, label: String) {
        if textBox == nil { insertTextBox(html: nil) }
        textBox?.insertLink(tag: "<a class=\"nlink\" contenteditable=\"false\" data-p=\"\(page)\" data-b=\"\(block)\" href=\"#\">", label: label)
    }

    /// Insert › Table: where the cursor is, or in a new text box.
    func insertTable(rows: Int, cols: Int) {
        guard doc != nil, !reading else { return }
        if textBox == nil { insertTextBox(html: nil) }
        textBox?.insertTable(rows: rows, cols: cols)
        textBox?.words.becomeFirstResponder()
        // the menu that closes can hand the keyboard back to what had it before
        let box = textBox
        for delay in [0.3, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak box] in
                if let box, self?.textBox === box, !box.words.isFirstResponder { box.words.becomeFirstResponder() }
            }
        }
    }

    func formulaAtCursor() -> EquationEdit? { textBox?.formulaAtCursor() }

    /// The equation window was closed with Done.
    func putEquation(_ e: EquationEdit) {
        if textBox == nil { insertTextBox(html: nil) }
        textBox?.putEquation(e)
        textBox?.words.becomeFirstResponder()
    }

    /// Ctrl+Shift: the direction of the lines you are in, or of the next text box.
    func setDirection(_ d: String) {
        if titleEditing { state?.titleRTL = d == "rtl"; return }
        if let b = textBox { b.format(.direction(d)); return }
        guard setup?.tool == .type, !reading else { return }
        nextDirection = d
        editor?.notice = d == "rtl" ? "The next text box runs from the right" : "The next text box runs from the left"
    }

    // MARK: where the box is

    /// Keep the box over its place on the page while scrolling and zooming; `sharpen` draws its text sharp again.
    func layoutTextBox(sharpen: Bool = false) {
        guard let b = textBox, let f = editingFrame else { return }
        let z = max(canvas.zoomScale, 0.01)
        b.transform = CGAffineTransform(scaleX: z, y: z)
        b.center = screenPoint(Double(f.midX), Double(f.midY))
        b.setZoom(z, sharpen: sharpen)
        layoutTextPicture()
    }

    @objc fileprivate func keyboardChanged(_ n: Notification) {
        guard let end = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let w = window else { return }
        let kb = convert(w.convert(end, from: nil), from: w)
        keyboardTop = kb.minY < bounds.maxY ? kb.minY : nil
        DispatchQueue.main.async { [weak self] in self?.keepCaretVisible() }
    }

    @objc fileprivate func keyboardHidden(_ n: Notification) { keyboardTop = nil }

    /// Scroll the page a little when the line you type in would be under the keyboard.
    private func keepCaretVisible() {
        guard let tv = textBox?.words, let top = keyboardTop, let pos = tv.selectedTextRange?.end else { return }
        let caret = convert(tv.caretRect(for: pos), from: tv)
        let over = caret.maxY + 28 - top
        if over > 0 { canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: canvas.contentOffset.y + over), animated: true) }
    }

    // MARK: the Home and Table tabs

    func format(_ c: TextCommand) {
        guard let b = textBox else {
            editor?.notice = "Tap a text box first — or Insert › Text box"
            return
        }
        b.format(c)
    }

    /// Show the look of the text at the cursor on the Home tab.
    private func updateTextState() {
        guard let b = textBox, isActive, let editor else { return }
        let st = b.state
        if editor.text != st { editor.text = st }
    }
}


// MARK: - Type: choose a text box or link pin, move it, make a text box wider, lock, delete; link pins

extension PageCanvasHost {
    private func block(_ id: String) -> JSON? { doc?.blocks.first { $0["id"]?.string == id } }
    private func blockLocked(_ id: String) -> Bool { block(id)?["lock"]?.truthy == true }
    private func blockFrame(_ id: String) -> CGRect? { paper.blockFrames.last { $0.id == id }?.frame }

    func selectBlock(_ id: String) {
        deselectPicture()
        selectedBlock = id
        liveBlock = nil
        blockBox.kind = paper.isPin(id) ? .pin : .text
        blockBox.isHidden = false
        bringSubviewToFront(blockBox)
        layoutBlockBox()
        editor?.activate(self)
    }

    func deselectBlock() {
        guard selectedBlock != nil else { return }
        selectedBlock = nil
        liveBlock = nil
        blockStart = nil
        blockBox.isHidden = true
    }

    private func layoutBlockBox() {
        guard let id = selectedBlock, let f = liveBlock ?? blockFrame(id) else { deselectBlock(); return }
        let c = [screenPoint(Double(f.minX), Double(f.minY)), screenPoint(Double(f.maxX), Double(f.minY)),
                 screenPoint(Double(f.maxX), Double(f.maxY)), screenPoint(Double(f.minX), Double(f.maxY))]
        blockBox.frame = bounds
        blockBox.show(corners: c, knob: c[0], locked: blockLocked(id))
    }

    private func blockBoxTapped(at p: CGPoint) {
        guard let id = selectedBlock, !paper.isPin(id) else { return }
        editBlock(id, tapAt: p)
    }

    private func editBlock(_ id: String, tapAt: CGPoint?) {
        guard let html = block(id)?["html"]?.string, let frame = blockFrame(id) else { return }
        guard RichText.canEdit(html) else {
            editor?.notice = "This text box has a table inside a table — change it on the computer"
            return
        }
        deselectBlock()
        beginTextEdit(id: id, html: html, frame: frame, tapAt: tapAt)
    }

    private func blockDragged(_ kind: PictureSelectionView.Drag, from a: CGPoint, to b: CGPoint, state: UIGestureRecognizer.State) {
        guard let id = selectedBlock, !blockLocked(id) else { return }
        if state == .began { blockStart = blockFrame(id) }
        guard let s = blockStart else { return }
        let p0 = pagePoint(a), p = pagePoint(b)
        let dx = p.x - p0.x, dy = p.y - p0.y
        var f = s
        if case .corner(let c) = kind, !paper.isPin(id) {
            // the corners make a text box wider or narrower; its height follows the text
            if c == 0 || c == 3 {
                let w = max(60, s.width - dx)
                f.origin.x = s.maxX - w
                f.size.width = w
            } else {
                f.size.width = max(60, s.width + dx)
            }
        } else {
            f = s.offsetBy(dx: dx, dy: dy)
        }
        switch state {
        case .began, .changed:
            liveBlock = paper.showBlock(id, at: f)
            layoutBlockBox()
        case .ended:
            blockStart = nil
            liveBlock = nil
            if f != s {
                let pin = paper.isPin(id)
                let name = kind == .move ? (pin ? "Move link" : "Move text") : "Resize text"
                changeBlock(id, name: name) { m in
                    m["x"] = .number(Double(f.minX.rounded()))
                    m["y"] = .number(Double(f.minY.rounded()))
                    if !pin { m["w"] = .number(Double(f.width.rounded())) }
                }
            } else {
                layoutBlockBox()
            }
        default:
            blockStart = nil
            liveBlock = nil
            paper.showBlock(id, at: s)
            layoutBlockBox()
        }
    }

    private func changeBlock(_ id: String, name: String, _ f: (inout [String: JSON]) -> Void) {
        guard let d = doc else { return }
        let old = d.blocks
        let new = old.map { b -> JSON in
            guard b["id"]?.string == id, var m = b.object else { return b }
            f(&m)
            return .object(m)
        }
        guard new != old else { return }
        setBlocks(new, undoTo: old, name: name)
        saveNow()
    }

    private func blockAction(_ a: PictureSelectionView.Action) {
        guard let id = selectedBlock, let d = doc else { return }
        let pin = paper.isPin(id)
        switch a {
        case .done: deselectBlock()
        case .edit: editBlock(id, tapAt: nil)
        case .copy: if let o = block(id) { copyPart(o, image: false) }
        case .cut:
            if let o = block(id) { copyPart(o, image: false) }
            deselectBlock()
            setBlocks(d.blocks.filter { $0["id"]?.string != id }, undoTo: d.blocks, name: "Cut")
            saveNow()
        case .open: openPin(id)
        case .delete:
            let old = d.blocks
            deselectBlock()
            setBlocks(old.filter { $0["id"]?.string != id }, undoTo: old, name: pin ? "Delete link" : "Delete text")
            saveNow()
            editor?.notice = "Deleted — Undo brings it back"
        case .lock, .unlock:
            changeBlock(id, name: a == .lock ? "Lock" : "Unlock") { m in
                if a == .lock { m["lock"] = 1 } else { m.removeValue(forKey: "lock") }
            }
            editor?.notice = a == .lock ? "Locked — it stays where it is" : "Unlocked"
        default: break
        }
    }

    /// Go to the page (and line) a link pin points to.
    private func openPin(_ id: String) {
        guard let html = block(id)?["html"]?.string, let t = RichText.linkTarget(html) else { return }
        endTextEdit()
        deselectBlock()
        editor?.openLink?(t.page, t.block)
    }

    /// A link to a page (or a line on it) as a small pin in the middle of what you see; Type moves it.
    func insertPin(page: String, block: String, label: String, at spot: CGPoint? = nil) {
        guard let d = doc, !reading else { return }
        endTextEdit()
        let v = visibleRect
        let id = newId()
        let html = "<a class=\"nlink\" contenteditable=\"false\" data-p=\"\(page)\" data-b=\"\(block)\" href=\"#\">" + RichText.escape(label) + "</a>"
        let o: JSON = .object(["id": .string(id), "x": .number(Double((spot?.x ?? v.midX - 80).rounded())), "y": .number(Double((spot?.y ?? v.minY + v.height * 0.3).rounded())),
                               "w": .number(220), "html": .string(html)])
        setBlocks(d.blocks + [o], undoTo: d.blocks, name: "Add link")
        saveNow()
        selectBlock(id)
        editor?.notice = "Link added — drag it where you want it, then tap ✓"
    }
}

// MARK: - pictures among the words of a box: size, side, to another line or box, out to the page and back

extension PageCanvasHost: UIDropInteractionDelegate {
    private func look(of id: String?) -> BoxLook { BoxLook(light: lightText, block: id.flatMap(block)) }

    /// The frame around the picture selected in the box you type in.
    private func layoutTextPicture() {
        guard let b = textBox, !reading, let p = b.picked else { textPictureBox?.isHidden = true; return }
        let v = textPictureBox ?? {
            let v = PictureSelectionView()
            v.kind = .inText
            v.accessibilityIdentifier = "textPicture"
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.onAction = { [weak self] a in self?.textPictureAction(a) }
            v.onDrag = { [weak self] kind, a, b, state in self?.textPictureDragged(kind, from: a, to: b, state: state) }
            addSubview(v)
            textPictureBox = v
            return v
        }()
        v.frame = bounds
        if v.isHidden { v.isHidden = false }
        bringSubviewToFront(v)
        let r = convert(p.rect, from: b)
        v.show(corners: [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)],
               knob: .zero, locked: false)
    }

    private func textPictureAction(_ a: PictureSelectionView.Action) {
        guard let b = textBox, let p = b.picked else { return }
        switch a {
        case .align(let side): b.format(.align(side))
        case .outOfText:
            let r = b.convert(p.rect, to: self)
            takeOut(at: pagePoint(r.origin))
        case .copy:
            b.copySelection(cut: false)
            editor?.notice = "Copied"
        case .cut:
            b.copySelection(cut: false)
            b.deletePicked()
        case .delete: b.deletePicked()
        default: break
        }
    }

    private func textPictureDragged(_ kind: PictureSelectionView.Drag, from a: CGPoint, to p: CGPoint, state: UIGestureRecognizer.State) {
        guard let b = textBox, let x = b.picked else { endPictureDrag(); return }
        if case .corner(let c) = kind {
            let z = max(canvas.zoomScale, 0.01)
            b.sizePicked(corner: c, dx: (p.x - a.x) / z, dy: (p.y - a.y) / z, state: state)
            return
        }
        switch state {
        case .began, .changed:
            if pictureGhost == nil {
                ghostStart = convert(x.rect, from: b)
                let g = UIImageView(frame: ghostStart)
                g.image = TextPictureStore.source(x.tag.id).flatMap { SVGImage.isSVGDataURL($0) ? nil : PictureCache.image($0) }
                if g.image == nil { g.backgroundColor = UIColor(Theme.accent).withAlphaComponent(0.25) }
                g.alpha = 0.55
                addSubview(g)
                pictureGhost = g
            }
            pictureGhost?.frame = ghostStart.offsetBy(dx: p.x - a.x, dy: p.y - a.y)
            showDrop(at: p)
        case .ended:
            let from = pagePoint(CGPoint(x: ghostStart.minX + p.x - a.x, y: ghostStart.minY + p.y - a.y))
            endPictureDrag()
            switch dropBox(at: p) {
            case .open: b.movePicked(to: b.convert(p, from: self))
            case .other(let id): move(to: id, at: pagePoint(p))
            case .none: takeOut(at: from)
            }
        default: endPictureDrag()
        }
    }

    private func endPictureDrag() {
        pictureGhost?.removeFromSuperview()
        pictureGhost = nil
        dropLine?.removeFromSuperview()
        dropLine = nil
    }

    private enum DropBox { case open, other(String), none }

    /// The text box something dropped here goes into.
    private func dropBox(at p: CGPoint) -> DropBox {
        let q = pagePoint(p)
        if let f = editingFrame, f.insetBy(dx: -6, dy: -6).contains(q) { return .open }
        if let id = paper.blockAt(q), id != editingBlock, !paper.isPin(id), !blockLocked(id), let html = block(id)?["html"]?.string, RichText.canEdit(html) { return .other(id) }
        return .none
    }

    /// Show between which lines it would go.
    private func showDrop(at p: CGPoint) {
        var r: CGRect?
        switch dropBox(at: p) {
        case .open: if let b = textBox { r = convert(b.gap(at: b.convert(p, from: self)).mark, from: b) }
        case .other(let id):
            if let m = paper.gap(in: id, at: pagePoint(p)) {
                let a = screenPoint(Double(m.minX), Double(m.minY)), z = screenPoint(Double(m.maxX), Double(m.minY))
                r = CGRect(x: a.x, y: a.y, width: z.x - a.x, height: 0)
            }
        case .none: break
        }
        guard let r else { dropLine?.removeFromSuperview(); dropLine = nil; return }
        let l = dropLine ?? {
            let l = UIView()
            l.backgroundColor = UIColor(Theme.accent)
            l.layer.cornerRadius = 1.5
            l.isUserInteractionEnabled = false
            addSubview(l)
            dropLine = l
            return l
        }()
        l.frame = CGRect(x: r.minX, y: r.minY - 1.5, width: r.width, height: 3)
        bringSubviewToFront(l)
    }

    private func html(of id: String) -> String { block(id)?["html"]?.string ?? "" }
    private func width(of id: String) -> CGFloat { CGFloat(max(60, block(id)?["w"]?.double ?? 300)) }

    /// A box changed without being opened: its new HTML and width ("" when nothing is left).
    private func changed(_ id: String, _ f: (BoxEditor) -> Void) -> (html: String, width: CGFloat) {
        let b = BoxEditor(html: html(of: id), width: width(of: id), look: look(of: id), direction: nil)
        f(b)
        return (b.finish(), b.width)
    }

    private func put(_ new: (html: String, width: CGFloat), in id: String, _ blocks: inout [JSON]) {
        guard let i = blocks.firstIndex(where: { $0["id"]?.string == id }), var m = blocks[i].object else { return }
        if new.html.isEmpty { blocks.remove(at: i); return }
        m["html"] = .string(new.html)
        if abs(max(60, m["w"]?.double ?? 300) - Double(new.width)) > 0.6 { m["w"] = .number(Double(new.width.rounded())) }
        blocks[i] = .object(m)
    }

    /// The selected picture of the open box out to the page (its top left corner goes to `at`): one step for the page.
    private func takeOut(at: CGPoint) {
        guard let b = textBox, let from = editingBlock, let p = b.picked else { return }
        let id = p.tag.id, size = p.rect.size
        endTextEdit() // what was typed is a step of its own
        guard let d = doc, block(from) != nil, var m = (d.images.first { $0["id"]?.string == id } ?? TextPictureStore.record(id))?.object else { return }
        let was = PageParts(blocks: d.blocks, images: d.images)
        var blocks = d.blocks
        put(changed(from) { $0.pick(id); $0.deletePicked() }, in: from, &blocks)
        m.removeValue(forKey: "in")
        m["x"] = .number(Double(max(0, at.x)).rounded())
        m["y"] = .number(Double(max(0, at.y)).rounded())
        m["w"] = .number(max(1, Double(size.width).rounded()))
        m["h"] = .number(max(1, Double(size.height).rounded()))
        m["r"] = 0
        setPage(PageParts(blocks: blocks, images: d.images.filter { $0["id"]?.string != id } + [.object(m)]), undoTo: was, name: "Move picture")
        saveNow()
        editor?.select(.type)
        selectPicture(id)
    }

    /// The selected picture of the open box to another box.
    private func move(to box: String, at p: CGPoint) {
        guard let b = textBox, let from = editingBlock, let x = b.picked, let f = blockFrame(box) else { return }
        let align = b.pickedAlign, id = x.tag.id
        endTextEdit()
        guard let d = doc, block(from) != nil, block(box) != nil else { return }
        let was = PageParts(blocks: d.blocks, images: d.images)
        var blocks = d.blocks
        let into = changed(box) { $0.setPicture(x.tag, at: CGPoint(x: p.x - f.minX, y: p.y - f.minY), align: align) }
        put(changed(from) { $0.pick(id); $0.deletePicked() }, in: from, &blocks)
        put(into, in: box, &blocks)
        setPage(PageParts(blocks: blocks, images: inside(d.images, id, box)), undoTo: was, name: "Move picture")
        saveNow()
        open(box, picked: id)
    }

    /// The records with this one standing in a box.
    private func inside(_ images: [JSON], _ id: String, _ box: String) -> [JSON] {
        images.map { o in
            guard o["id"]?.string == id, var m = o.object else { return o }
            for k in ["lock", "back"] { m.removeValue(forKey: k) }
            m["in"] = .string(box)
            m["r"] = 0
            return .object(m)
        }
    }

    private func open(_ box: String, picked id: String) {
        guard let f = blockFrame(box) else { return }
        beginTextEdit(id: box, html: html(of: box), frame: f, tapAt: nil)
        textBox?.pick(id)
    }

    /// "Into the text": into the box it covers most, else into a new box in its place.
    private func pictureIntoText(_ id: String) {
        guard let d = doc, let o = picture(id), !reading else { return }
        let c = PictureBox(o).corners
        let xs = c.map { $0.0 }, ys = c.map { $0.1 }
        let r = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        var box: (id: String, frame: CGRect)?, most: CGFloat = 0
        for (bid, f) in paper.blockFrames where !paper.isPin(bid) && !blockLocked(bid) && RichText.canEdit(html(of: bid)) {
            let both = f.insetBy(dx: -12, dy: -12).intersection(r)
            if !both.isNull, both.width * both.height > most { most = both.width * both.height; box = (bid, f) }
        }
        let tag = TextPictures.Tag(id: id, w: max(1, o["w"]?.double ?? 100), h: max(1, o["h"]?.double ?? 100))
        TextPictureStore.remember(o)
        let was = PageParts(blocks: d.blocks, images: d.images)
        var blocks = d.blocks
        let into: String
        if let box {
            into = box.id
            let at = CGPoint(x: min(max(r.midX - box.frame.minX, 1), box.frame.width - 1), y: min(max(r.minY - box.frame.minY, 1), box.frame.height - 1))
            put(changed(into) { $0.setPicture(tag, at: at, align: nil) }, in: into, &blocks)
        } else {
            into = newId()
            blocks.append(.object(["id": .string(into), "x": .number(Double(max(0, r.minX)).rounded()), "y": .number(Double(max(0, r.minY)).rounded()),
                                   "w": .number(max(460, tag.w).rounded()), "html": .string("<div dir=\"ltr\">" + tag.html + "</div><div dir=\"auto\"><br></div>")]))
        }
        deselectPicture()
        setPage(PageParts(blocks: blocks, images: inside(d.images, id, into)), undoTo: was, name: "Into the text")
        saveNow()
        open(into, picked: id)
    }

    // MARK: dropped from another app

    func dropInteraction(_ i: UIDropInteraction, canHandle s: UIDropSession) -> Bool { !reading && doc != nil && s.canLoadObjects(ofClass: UIImage.self) }

    func dropInteraction(_ i: UIDropInteraction, sessionDidUpdate s: UIDropSession) -> UIDropProposal {
        showDrop(at: s.location(in: self))
        return UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ i: UIDropInteraction, sessionDidExit s: UIDropSession) { endPictureDrag() }
    func dropInteraction(_ i: UIDropInteraction, sessionDidEnd s: UIDropSession) { endPictureDrag() }

    func dropInteraction(_ i: UIDropInteraction, performDrop s: UIDropSession) {
        let at = s.location(in: self)
        let page = pageId
        endPictureDrag()
        _ = s.loadObjects(ofClass: UIImage.self) { [weak self] found in
            guard let self, self.pageId == page else { return }
            for case let image as UIImage in found {
                guard let r = PictureMaker.record(image) else { continue }
                switch self.dropBox(at: at) {
                case .open: break
                case .other(let id): self.editBlock(id, tapAt: nil)
                case .none: self.addPicture(r, at: self.pagePoint(at)); continue
                }
                if let b = self.textBox { b.dropPicture(r, at: b.convert(at, from: self)) }
            }
        }
    }
}
