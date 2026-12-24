import AppKit
import SwiftUI
import BStoeqCore

/// The disk browser as columns: each folder on the way to the open one keeps its list on
/// screen, so a neighbour can be opened without going back first. Only the last column
/// holds ticks; ticking an item further left makes its column the last one.
struct DiskColumnsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var disk: DiskScanManager
    let trash: ([DiskRow]) -> Void

    private static let width: CGFloat = 236
    private static let height: CGFloat = 430
    private func L(_ key: String, _ arguments: CVarArg...) -> String { model.localizer.text(key, arguments: arguments) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    // A folder is its column's identity: opening another one in the same
                    // place starts at the top, while the columns before it stay put.
                    ForEach(Array(disk.trail.enumerated()), id: \.element.columnID) { depth, node in
                        DiskColumn(model: model, disk: disk, depth: depth, folder: node, rows: rows(at: depth), trash: trash)
                            .frame(width: Self.width, height: Self.height)
                            .id(node.columnID)
                        Divider()
                    }
                }
            }
            .onAppear { proxy.scrollTo(disk.trail.last?.columnID, anchor: .trailing) }
            .onChange(of: disk.trail.last?.columnID) { _, id in
                withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(id, anchor: .trailing) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
        .accessibilityIdentifier("disk-columns")
    }

    private func rows(at depth: Int) -> [DiskRow] {
        if depth < disk.trail.count - 1 { return disk.parents.indices.contains(depth) ? disk.parents[depth] : [] }
        return disk.rows.isEmpty && disk.loading ? disk.recalled : disk.rows
    }
}

private extension DiskNode {
    var columnID: ObjectIdentifier { ObjectIdentifier(self) }
}

private struct DiskColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var disk: DiskScanManager
    let depth: Int
    let folder: DiskNode
    let rows: [DiskRow]
    let trash: ([DiskRow]) -> Void
    @State private var limit = DiskView.pageSize

    private var isOpen: Bool { depth == disk.trail.count - 1 }
    /// The folder of this column that the next column shows. A column that is just being removed is drawn once
    /// more, when the trail is already shorter than its place in it.
    private var next: DiskNode? { disk.trail.indices.contains(depth + 1) ? disk.trail[depth + 1] : nil }
    private func L(_ key: String, _ arguments: CVarArg...) -> String { model.localizer.text(key, arguments: arguments) }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if rows.isEmpty {
                    Text(isOpen && disk.loading ? L("Klasör okunuyor…") : L("Bu klasör boş."))
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).padding(22)
                }
                ForEach(rows.prefix(limit)) { rowView($0) }
                if rows.count > limit {
                    Button(L("Daha fazla göster (%d öğe daha)", rows.count - limit)) { limit += DiskView.pageSize }
                        .buttonStyle(.link).font(.system(size: 10)).padding(10)
                }
            }.padding(.vertical, 4)
        }
    }

    private func rowView(_ row: DiskRow) -> some View {
        let lock = disk.lock(for: row)
        let selected = isOpen && disk.selection.contains(row.id)
        let leads = next != nil && row.node === next
        let size = row.unreadable ? nil : row.size
        let opens = row.node != nil && !row.unreadable
        return HStack(spacing: 7) {
            Group {
                if lock != nil {
                    Image(systemName: "lock").font(.system(size: 9)).foregroundStyle(.tertiary).help(L(DiskView.reason(lock)))
                } else {
                    Toggle(row.name, isOn: Binding(get: { selected }, set: { _ in disk.toggle(row, at: depth) }))
                        .toggleStyle(.checkbox).labelsHidden().controlSize(.small).disabled(disk.trashing)
                        .accessibilityIdentifier("disk-column-select-\(row.name)")
                }
            }.frame(width: 16)
            Button { if opens { disk.open(row, at: depth) } else { disk.toggle(row, at: depth) } } label: {
                HStack(spacing: 7) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.path)).resizable().interpolation(.high)
                        .frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(row.name).font(.system(size: 11, weight: leads ? .semibold : .regular))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(size.map { DiskView.bytes($0, language: model.localizer.language) } ?? "—").font(.system(size: 10, weight: .medium)).monospacedDigit()
                        .foregroundStyle(DiskView.color(of: size)).lineLimit(1).fixedSize()
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.tertiary)
                        .opacity(opens ? 1 : 0).accessibilityHidden(true)
                }.padding(.vertical, 5).padding(.trailing, 9).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(disk.trashing || (!opens && lock != nil))
                .help(row.name)
                .accessibilityHint(opens ? L("Klasörü aç") : "")
                .accessibilityAddTraits(leads ? .isSelected : [])
                .accessibilityIdentifier("disk-column-open-\(row.name)")
        }
        .padding(.leading, 9)
        .background(leads ? Palette.accent.opacity(0.14) : selected ? Palette.accent.opacity(0.07) : .clear)
        .contextMenu {
            if opens { Button(L("Klasörü aç")) { disk.open(row, at: depth) } }
            Button(L("Finder’da göster")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
            // Only the open folder's rows can be moved; elsewhere the checkbox leads there.
            if isOpen, lock == nil {
                Divider()
                Button(L("Çöp Sepeti’ne taşı")) { trash([row]) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("disk-column-row")
    }
}
