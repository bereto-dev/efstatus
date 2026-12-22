import Cocoa

private let PANEL_W: CGFloat = 300
private let PAD:     CGFloat = 12

class PopupPanel: NSPanel {

    private let batteryLabel = label("ECOFLOW", size: 9,  weight: .semibold, alpha: 0.45)
    private let percentLabel = label("—",       size: 26, weight: .bold,     alpha: 1)
    private let whLabel      = label("",        size: 11, weight: .regular,  alpha: 0.5)
    private let progressBar  = ProgressBar()
    private let limitLabels  = LimitLabels()
    private let tempPill     = TempPill()
    private let healthPill   = HealthPill()
    private let faultBanner  = FaultBanner()
    private var faultWidth: NSLayoutConstraint!
    private let timeBoltView = makeTimeBolt()
    private let timeLabel    = label("",        size: 11, weight: .medium,   alpha: 0.75)

    private let inTitleLabel  = label("INPUT",  size: 9,  weight: .semibold, alpha: 0.45)
    private let inWLabel      = label("— W",    size: 13, weight: .bold,     alpha: 1)
    private let outTitleLabel = label("OUTPUT", size: 9,  weight: .semibold, alpha: 0.45)
    private let outWLabel     = label("— W",    size: 13, weight: .bold,     alpha: 1)

    // Per-pack row (MAIN / EXTRA), shown only when an extra battery is attached.
    private var packCols: [(title: NSTextField, temp: TempPill, health: HealthPill, value: NSTextField, col: NSStackView)] = []
    private var packsRow: NSStackView!
    private var packsRowWidth: NSLayoutConstraint!
    private let packsDiv = Divider()
    private var packsDivWidth: NSLayoutConstraint!

    private let refreshButton = RefreshButton()
    private let closeButton   = RefreshButton(symbol: "xmark", label: "Close")
    var onRefresh: (() -> Void)?
    var onClose: (() -> Void)?

    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: PANEL_W, height: 160),
            styleMask:   [.borderless, .nonactivatingPanel],
            backing:     .buffered,
            defer:       false
        )
        isFloatingPanel    = true
        level              = .popUpMenu
        backgroundColor    = .clear
        isOpaque           = false
        hasShadow          = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        buildUI()
    }

    private func buildUI() {
        let root = NSView(frame: contentView!.bounds)
        root.autoresizingMask = [.width, .height]
        contentView = root

        let card = CardView()
        card.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: root.topAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            card.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            card.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -6),
        ])

        inWLabel.textColor  = NSColor(red: 0.25, green: 0.90, blue: 0.50, alpha: 1)
        outWLabel.textColor = NSColor(red: 1.00, green: 0.42, blue: 0.38, alpha: 1)

        // Header row: refresh button + model name … health badge + close button
        let headerSpacer = NSView()
        headerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        refreshButton.onTap = { [weak self] in self?.onRefresh?() }
        closeButton.onTap   = { [weak self] in self?.onClose?() }
        let headerRow = hstack([refreshButton, batteryLabel, headerSpacer, tempPill, healthPill, closeButton], spacing: 6, align: .centerY)
        headerRow.setCustomSpacing(4, after: refreshButton)
        healthPill.isHidden = true

        // Percent row
        let pctRow = hstack([percentLabel, whLabel], spacing: 6, align: .lastBaseline)

        // Progress bar
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.heightAnchor.constraint(equalToConstant: ProgressBar.height).isActive = true
        limitLabels.translatesAutoresizingMaskIntoConstraints = false
        limitLabels.heightAnchor.constraint(equalToConstant: 11).isActive = true

        // Divider
        let div = Divider()

        // Watts row — two columns pushed to each edge
        let inCol  = vstack([inTitleLabel,  inWLabel],  spacing: 1)
        let outCol = vstack([outTitleLabel, outWLabel], spacing: 1)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let wattsRow = hstack([inCol, spacer, outCol], spacing: 0, align: .top)

        let timeRow = hstack([timeBoltView, timeLabel], spacing: 4, align: .centerY)

        // Pack row — one column per pack, outer columns pushed to the edges like the watts row
        packCols = (0..<3).map { _ in
            let t = label("", size: 9,  weight: .semibold, alpha: 0.45)
            let d = TempPill()
            let h = HealthPill()
            // Two columns have no room for the temperature and "♡ NN% · NNN cycles" side by side.
            h.onDetail = { [weak d] on in d?.isCovered = on }
            let v = label("", size: 11, weight: .medium,   alpha: 0.85)
            return (t, d, h, v, vstack([hstack([t, d, h], spacing: 5, align: .centerY), v], spacing: 2))
        }
        packsRow = NSStackView(views: packCols.map { $0.col })
        packsRow.orientation  = .horizontal
        packsRow.alignment    = .top
        packsRow.distribution = .equalSpacing

        let stack = NSStackView(views: [
            headerRow,
            faultBanner,
            pctRow,
            progressBar,
            limitLabels,
            timeRow,
            packsDiv,
            packsRow,
            div,
            wattsRow,
        ])
        stack.orientation = .vertical
        stack.alignment   = .leading
        stack.spacing     = 6
        stack.edgeInsets  = NSEdgeInsets(top: PAD, left: PAD, bottom: PAD, right: PAD)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(3, after: progressBar)
        stack.setCustomSpacing(8, after: limitLabels)

        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            headerRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2),
            progressBar.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2),
            limitLabels.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2),
            div.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2),
            wattsRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2),
        ])
        packsRowWidth = packsRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2)
        packsRowWidth.isActive = true
        packsDivWidth = packsDiv.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2)
        packsDivWidth.isActive = true
        packsRow.isHidden = true
        packsDiv.isHidden = true
        limitLabels.isHidden = true
        faultWidth = faultBanner.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -PAD * 2)
        faultWidth.isActive = true
        faultBanner.isHidden = true
        stack.setCustomSpacing(8, after: headerRow)
        stack.setCustomSpacing(8, after: faultBanner)
    }

    private func setPacks(_ packs: [BatteryPack]) {
        let show = packs.count > 1
        if show {
            let compact = packs.count > 2   // three columns don't fit "NN% · NNNN Wh" nor both badges
            for (i, c) in packCols.enumerated() {
                guard i < packs.count else { c.col.isHidden = true; continue }
                let p = packs[i]
                let pct = p.soc.map { "\($0)%" } ?? "—"
                c.col.isHidden      = false
                c.title.stringValue = p.name
                c.health.set(soh: p.soh, cycles: p.cycles, name: p.name)
                c.temp.set(compact ? nil : p.tempC, name: p.name)
                c.value.stringValue = compact ? p.tempC.map { "\(pct) · \(TemperatureUnit.current.label($0))" } ?? pct : p.remainWh.map { "\(pct) · \($0) Wh" } ?? pct
            }
        }
        guard packsRow.isHidden == show else { return }
        packsRow.isHidden = !show
        packsDiv.isHidden = !show
        // A hidden view is detached from the stack, which removes its width constraint; restore it.
        if show { packsRowWidth.isActive = true; packsDivWidth.isActive = true; packsDiv.needsDisplay = true }
    }

    private func blankReadings() {
        tempPill.blank()
        for c in packCols { c.value.stringValue = "—"; c.temp.blank() }
    }

    func update(_ st: EFStatus) {
        batteryLabel.stringValue = st.deviceLabel
        percentLabel.stringValue = st.socLabel
        whLabel.stringValue      = st.remainWh != nil ? "\(st.remainWh!) Wh" : ""
        progressBar.progress     = st.socProgress
        progressBar.limit        = st.chargeLimit
        progressBar.floor        = st.dischargeFloor
        limitLabels.set(floor: st.dischargeFloor, limit: st.chargeLimit)
        if limitLabels.isHidden == (st.dischargeFloor != nil || st.chargeLimit != nil) {
            limitLabels.isHidden.toggle()
        }
        timeLabel.attributedStringValue = timeText(st.timeParts)
        faultBanner.set(st.faults)
        if faultBanner.isHidden == !st.faults.isEmpty {
            faultBanner.isHidden = st.faults.isEmpty
            if !faultBanner.isHidden { faultWidth.isActive = true }
        }
        // With an extra battery, temperature and health show per pack instead.
        tempPill.set(st.packs.count > 1 ? nil : st.tempC, name: nil)
        healthPill.set(soh: st.packs.count > 1 ? nil : st.soh, cycles: st.cycles, name: nil)
        inWLabel.stringValue     = "\(Int(st.inW)) W"
        outWLabel.stringValue    = "\(Int(st.outW)) W"
        timeBoltView.isHidden    = !st.hasTimeEstimate
        setPacks(st.packs)
        refreshButton.setLoading(false)

        contentView?.layoutSubtreeIfNeeded()
        let fit = contentView!.fittingSize
        setContentSize(NSSize(width: PANEL_W, height: fit.height))
    }

    private func timeText(_ parts: (main: String, note: String?)) -> NSAttributedString {
        let out = NSMutableAttributedString(string: parts.main, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.75)])
        if let n = parts.note {
            out.append(NSAttributedString(string: " · \(n)", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(0.45)]))
        }
        return out
    }

    func setRefreshing() {
        percentLabel.stringValue = "—"
        whLabel.stringValue      = ""
        progressBar.progress     = 0
        timeLabel.stringValue    = "Updating…"
        timeLabel.textColor      = NSColor.white.withAlphaComponent(0.4)
        timeBoltView.isHidden    = true
        blankReadings()
        inWLabel.stringValue     = "— W"
        outWLabel.stringValue    = "— W"
        refreshButton.setLoading(true)
    }

    func setOffline() {
        percentLabel.stringValue = "—"
        whLabel.stringValue      = ""
        progressBar.progress     = 0
        timeLabel.stringValue    = "Lost connection"
        timeLabel.textColor      = NSColor.white.withAlphaComponent(0.4)
        timeBoltView.isHidden    = true
        blankReadings()
        inWLabel.stringValue     = "— W"
        outWLabel.stringValue    = "— W"
        refreshButton.setLoading(false)
    }
}

// MARK: – Helpers

private func makeTimeBolt() -> NSImageView {
    let iv = NSImageView()
    let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
    iv.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(cfg)
    iv.contentTintColor = NSColor.white.withAlphaComponent(0.75)
    iv.translatesAutoresizingMaskIntoConstraints = false
    return iv
}

private func label(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSTextField {
    let f = NSTextField(labelWithString: s)
    f.font      = .systemFont(ofSize: size, weight: weight)
    f.textColor = NSColor.white.withAlphaComponent(alpha)
    return f
}

private func hstack(_ views: [NSView], spacing: CGFloat, align: NSLayoutConstraint.Attribute) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .horizontal
    s.alignment   = align == .lastBaseline ? .lastBaseline : .centerY
    s.spacing     = spacing
    return s
}

private func vstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = .vertical
    s.alignment   = .leading
    s.spacing     = spacing
    return s
}

// MARK: – CardView / ProgressBar / Divider

private class CardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12)
        NSColor(red: 0.12, green: 0.12, blue: 0.13, alpha: 0.97).setFill()
        path.fill()
    }
}

class ProgressBar: NSView {
    static let height: CGFloat = 9   // 5 pt bar plus room for the limit ticks
    var progress: Double = 0 { didSet { needsDisplay = true } }
    var limit: Int?  { didSet { needsDisplay = true } }   // charge limit (%)
    var floor: Int?  { didSet { needsDisplay = true } }   // usable floor (%)

    override func draw(_ dirtyRect: NSRect) {
        let bar = NSRect(x: 0, y: 2, width: bounds.width, height: 5)
        let bg = NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(0.12).setFill()
        bg.fill()
        let w = bar.width * CGFloat(min(max(progress, 0), 1))
        if w > 0 {
            let fill = NSBezierPath(roundedRect: NSRect(x: 0, y: bar.minY, width: w, height: bar.height), xRadius: 3, yRadius: 3)
            let color: NSColor
            switch progress {
            case 0.51...: color = NSColor(red: 0.196, green: 1.000, blue: 0.431, alpha: 1) // > 50% green
            case 0.21...: color = NSColor(red: 1.000, green: 0.608, blue: 0.000, alpha: 1) // 21–50% orange
            default:      color = NSColor(red: 1.000, green: 0.176, blue: 0.176, alpha: 1) // ≤ 20% red
            }
            color.setFill()
            fill.fill()
        }
        // Above the charge limit: hatched, out of reach with the device's settings.
        if let l = limit {
            let x = bar.width * CGFloat(l) / 100
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).addClip()
            NSRect(x: x, y: bar.minY, width: bar.width - x, height: bar.height).clip()
            NSColor.white.withAlphaComponent(0.22).setStroke()
            let hatch = NSBezierPath(); hatch.lineWidth = 1
            var hx = x - bar.height
            while hx < bar.width { hatch.move(to: NSPoint(x: hx, y: bar.minY)); hatch.line(to: NSPoint(x: hx + bar.height, y: bar.maxY)); hx += 3 }
            hatch.stroke()
            NSGraphicsContext.restoreGraphicsState()
            tick(at: x, alpha: 0.7)
        }
        if let f = floor { tick(at: bar.width * CGFloat(f) / 100, alpha: 0.45) }
    }

    private func tick(at x: CGFloat, alpha: CGFloat) {
        NSColor.white.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: x - 1, y: 0, width: 2, height: bounds.height), xRadius: 1, yRadius: 1).fill()
    }
}

/// "10%" and "90%" under the bar, each centred on its tick.
class LimitLabels: NSView {
    private var floor: Int?, limit: Int?
    func set(floor: Int?, limit: Int?) {
        guard floor != self.floor || limit != self.limit else { return }
        self.floor = floor; self.limit = limit; needsDisplay = true
    }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.45)]
        for v in [floor, limit].compactMap({ $0 }) {
            let s = NSAttributedString(string: "\(v)%", attributes: attrs)
            let w = s.size().width
            let x = min(max(bounds.width * CGFloat(v) / 100 - w / 2, 0), bounds.width - w)
            s.draw(at: NSPoint(x: x, y: 0))
        }
    }
}

/// Red banner under the model name, one line per active fault.
class FaultBanner: NSView {
    private let text = NSTextField(wrappingLabelWithString: "")
    private var last: [String] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        layer?.backgroundColor = NSColor(red: 1, green: 0.27, blue: 0.23, alpha: 0.16).cgColor
        layer?.borderColor = NSColor(red: 1, green: 0.27, blue: 0.23, alpha: 0.35).cgColor
        text.isSelectable = false
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ faults: [(name: String, code: Int)]) {
        let lines = faults.map { "\($0.name)|\($0.code)" }
        guard lines != last else { return }
        last = lines
        let red = NSColor(red: 1, green: 0.41, blue: 0.38, alpha: 1)
        let out = NSMutableAttributedString()
        for (i, f) in faults.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n")) }
            out.append(NSAttributedString(string: "⚠ \(f.name)", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: red]))
            out.append(NSAttributedString(string: " · code \(f.code)", attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: red.withAlphaComponent(0.8)]))
        }
        let para = NSMutableParagraphStyle(); para.lineSpacing = 2
        out.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: out.length))
        text.attributedStringValue = out
    }
}

/// Small grey badge: the shared look of the temperature and health badges.
class Pill: NSView {
    fileprivate let text = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
        text.font = .systemFont(ofSize: 9, weight: .semibold)
        text.textColor = NSColor.white.withAlphaComponent(0.6)
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            text.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// The unit chosen in Settings. Readings stay in °C everywhere else (EcoFlow's own unit), diagnostics included.
enum TemperatureUnit: String, CaseIterable {
    case celsius, fahrenheit

    private static let key = "temperatureUnit"

    static var current: TemperatureUnit {
        get { UserDefaults.standard.string(forKey: key).flatMap(TemperatureUnit.init) ?? .celsius }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var symbol: String { self == .celsius ? "°C" : "°F" }
    var name: String { self == .celsius ? "Celsius" : "Fahrenheit" }

    func value(_ celsius: Int) -> Int {
        self == .celsius ? celsius : Int((Double(celsius) * 9 / 5 + 32).rounded())
    }
    func label(_ celsius: Int) -> String { "\(value(celsius))\(symbol)" }
}

/// "28°C" or "82°F" badge, hidden when the device doesn't report a temperature.
class TempPill: Pill {
    private var hasValue = false
    /// Makes room for the health badge next to it while that one is expanded.
    var isCovered = false { didSet { refresh() } }

    func set(_ celsius: Int?, name: String?) {
        hasValue = celsius != nil
        if let c = celsius {
            let unit = TemperatureUnit.current
            text.stringValue = unit.label(c)
            setAccessibilityLabel("\(name.map { "\($0.capitalized) battery" } ?? "Battery") temperature \(unit.value(c)) degrees \(unit.name)")
        }
        refresh()
    }
    /// No live reading: keep the badge, drop the number.
    func blank() { text.stringValue = "—"; setAccessibilityLabel("Battery temperature unavailable") }

    private func refresh() {
        let hide = isCovered || !hasValue
        if isHidden != hide { isHidden = hide }
    }
}

/// "♡ 98%" badge. Hovering it shows the charge cycles in place: the popup is a non-activating
/// panel of a menu bar app, where standard tooltips don't appear.
class HealthPill: Pill {
    private var short = "", long = ""
    var onDetail: ((Bool) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    // Mouse events go to the pill, not its label.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    func set(soh: Int?, cycles: Int?, name: String?) {
        guard let soh else { isHidden = true; return }
        isHidden = false
        short = "♡ \(soh)%"
        long  = cycles.map { "♡ \(soh)% · \($0) cycles" } ?? short
        if text.stringValue != short && text.stringValue != long { text.stringValue = short }
        let who = name.map { "\($0.capitalized) battery" } ?? "Battery"
        setAccessibilityLabel("\(who) health \(soh)%" + (cycles.map { ", \($0) charge cycles" } ?? ""))
    }

    func showDetail(_ on: Bool) {
        text.stringValue = on ? long : short
        onDetail?(on && long != short)
        layer?.backgroundColor = NSColor.white.withAlphaComponent(on ? 0.16 : 0.09).cgColor
    }
    override func mouseEntered(with event: NSEvent) { showDetail(true) }
    override func mouseExited(with event: NSEvent)  { showDetail(false) }
}

private class Divider: NSView {
    override var intrinsicContentSize: NSSize { NSSize(width: -1, height: 1) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.withAlphaComponent(0.1).setFill()
        bounds.fill()
    }
}

class RefreshButton: NSView {
    var onTap: (() -> Void)?
    private let imageView = NSImageView()
    private var isLoading = false
    private var spinTimer: Timer?

    convenience override init(frame: NSRect) { self.init(symbol: "arrow.clockwise", label: "Refresh") }

    init(symbol: String, label: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
        let cfg = NSImage.SymbolConfiguration(pointSize: symbol == "xmark" ? 10 : 11, weight: .medium)
        imageView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(cfg)
        toolTip = label
        imageView.contentTintColor = NSColor.white.withAlphaComponent(0.4)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthAnchor.constraint(equalToConstant: 16),
            heightAnchor.constraint(equalToConstant: 16),
        ])
        let click = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(click)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setLoading(_ loading: Bool) {
        isLoading = loading
        if loading {
            imageView.contentTintColor = NSColor.white.withAlphaComponent(0.6)
            startSpin()
        } else {
            stopSpin()
            imageView.contentTintColor = NSColor.white.withAlphaComponent(0.4)
            imageView.layer?.removeAllAnimations()
        }
    }

    private func startSpin() {
        imageView.wantsLayer = true
        guard let layer = imageView.layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position    = CGPoint(x: imageView.bounds.midX, y: imageView.bounds.midY)
        let rotation = CABasicAnimation(keyPath: "transform.rotation")
        rotation.fromValue   = 0
        rotation.toValue     = -CGFloat.pi * 2
        rotation.duration    = 0.8
        rotation.repeatCount = .infinity
        layer.add(rotation, forKey: "spin")
    }

    private func stopSpin() {
        imageView.layer?.removeAnimation(forKey: "spin")
    }

    @objc private func tapped() {
        guard !isLoading else { return }
        onTap?()
    }
}
