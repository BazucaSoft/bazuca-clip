import AppKit

/// The list shown at the mouse cursor. Its size and position are worked out before it is put on screen,
/// so it appears once, already in its final place.
final class Popup: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    /// Liquid Glass geometry: the row highlight is concentric with the panel (radius = panel radius − inset).
    static let radius: CGFloat = 14, inset: CGFloat = 6
    private let width: CGFloat = 450, maxHeight: CGFloat = 800, rowHeight: CGFloat = 26, inset = Popup.inset
    private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let table = HoverTable()
    private let cellID = NSUserInterfaceItemIdentifier("cell")
    private var items: [String] = []
    var onPick: ((String) -> Void)?

    var isOpen: Bool { panel.isVisible }

    override init() {
        super.init()
        // A non-activating panel takes the keyboard without activating clip: the app being typed in
        // stays frontmost, so ⌘V lands there right after a pick.
        panel.setContentSize(NSSize(width: width, height: 100))  // real size set in show()
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false  // the glass draws its own edge; a window shadow outlines the corners in dark
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self

        let bg = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        bg.autoresizingMask = [.width, .height]
        panel.contentView = glassView(bg, radius: Popup.radius)

        let col = NSTableColumn(identifier: .init("text"))
        col.width = width
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onKey = { [weak self] in self?.key($0) ?? false }

        let scroll = NSScrollView(frame: bg.bounds.insetBy(dx: 0, dy: inset))
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        bg.addSubview(scroll)
    }

    func show(_ items: [String]) {
        self.items = items
        let loc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main else { return }
        let vf = screen.visibleFrame
        let h = min(CGFloat(max(items.count, 1)) * rowHeight + 2 * inset, maxHeight, vf.height)
        // Top-left corner at the cursor; moved left / up only as much as needed to stay on the screen.
        var x = min(loc.x, vf.maxX - width), y = loc.y - h
        if y < vf.minY { y = min(loc.y, vf.maxY - h) }
        x = max(x, vf.minX); y = max(y, vf.minY)
        panel.setFrame(NSRect(x: x, y: y, width: width, height: h), display: false)
        table.reloadData()
        table.sizeLastColumnToFit()
        if !items.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        table.scrollRowToVisible(0)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
    }

    func close() { panel.orderOut(nil) }

    private func pick(_ row: Int) {
        guard items.indices.contains(row) else { return }
        close()
        onPick?(items[row])
    }

    @objc private func clicked() { pick(table.clickedRow) }

    private func key(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 36, 76: pick(table.selectedRow); return true  // Return, Enter
        case 53: close(); return true                      // Esc
        default: return false                              // arrows etc.: the table's own handling
        }
    }

    // Clicking anywhere else closes it, like a menu.
    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { max(items.count, 1) }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { !items.isEmpty }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { Row() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTableCellView ?? makeCell()
        if items.isEmpty {
            cell.textField?.stringValue = "Clipboard history is empty"
            cell.textField?.textColor = .secondaryLabelColor
        } else {
            cell.textField?.stringValue = Popup.preview(items[row])
            cell.textField?.textColor = .labelColor
        }
        return cell
    }

    private func makeCell() -> NSTableCellView {
        let tf = NSTextField(labelWithString: "")
        tf.font = .systemFont(ofSize: 13)
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        let cell = NSTableCellView()
        cell.identifier = cellID
        cell.textField = tf
        cell.addSubview(tf)
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -16),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// One line: only the start of long texts is drawn, with line breaks and tabs shown as spaces.
    private static func preview(_ s: String) -> String {
        String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

}

private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Selection follows the mouse, like a menu.
private final class HoverTable: NSTableView {
    var onKey: ((NSEvent) -> Bool)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let r = row(at: convert(event.locationInWindow, from: nil))
        if r >= 0, r != selectedRow, delegate?.tableView?(self, shouldSelectRow: r) ?? true {
            selectRowIndexes([r], byExtendingSelection: false)
        }
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

/// Menu-style highlight in the accent colour, inset like the panel's padding and concentric with its corners.
private final class Row: NSTableRowView {
    override var isEmphasized: Bool { get { true } set {} }

    override func drawSelection(in dirtyRect: NSRect) {
        let r = Popup.radius - Popup.inset
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: Popup.inset, dy: 1), xRadius: r, yRadius: r).fill()
    }
}

/// Liquid Glass on macOS 26; a blurred menu background with the same shape on older systems.
private func glassView(_ content: NSView, radius: CGFloat) -> NSView {
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: content.frame)
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }
    let blur = NSVisualEffectView(frame: content.frame)
    blur.material = .menu
    blur.blendingMode = .behindWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = radius
    blur.layer?.masksToBounds = true
    blur.addSubview(content)
    return blur
}
