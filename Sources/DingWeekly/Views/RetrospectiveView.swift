import DingWeeklyCore
import SwiftUI
import AppKit

struct RetrospectiveView: View {
@Bindable var store: WorkStore
@MyState private var selectedFiles: Set<URL> = []
@MyState private var scope: RetrospectiveScope = .monthly
@MyState private var quickFilter: String = "全部"

private let filters: [(String, (ArchivedWeekFile) -> Bool)] = [
("全部", { _ in true }),
("Q1", { $0.months.contains(where: { (1...3).contains($0) }) }),
("Q2", { $0.months.contains(where: { (4...6).contains($0) }) }),
("Q3", { $0.months.contains(where: { (7...9).contains($0) }) }),
("Q4", { $0.months.contains(where: { (10...12).contains($0) }) }),
("上半年", { $0.months.contains(where: { (1...6).contains($0) }) }),
("下半年", { $0.months.contains(where: { (7...12).contains($0) }) })
]

var body: some View {
HStack(spacing: 0) {
VStack(alignment: .leading, spacing: 10) {
HStack {
Text("归档周报 (\(store.archivedWeeks.count))").font(.headline)
Spacer()
Button("刷新") { store.reloadArchives() }.buttonStyle(.plain).font(.caption)
}
ScrollView(.horizontal) {
HStack(spacing: 6) {
ForEach(filters, id: \.0) { name, _ in
Button(name) { quickFilter = name }
.buttonStyle(.bordered)
.tint(quickFilter == name ? Color(red: 0, green: 0.659, blue: 0.349) : .secondary)
.controlSize(.small)
}
ForEach(1...12, id: \.self) { month in
Button("\(month)月") { quickFilter = "\(month)" }
.buttonStyle(.bordered)
.tint(quickFilter == "\(month)" ? Color(red: 0, green: 0.659, blue: 0.349) : .secondary)
.controlSize(.small)
}
}
}
ScrollView {
LazyVStack(alignment: .leading, spacing: 6) {
ForEach(displayedFiles) { file in
HStack(spacing: 8) {
Image(systemName: selectedFiles.contains(file.fileURL) ? "checkmark.square.fill" : "square")
.foregroundStyle(selectedFiles.contains(file.fileURL) ? Color(red: 0, green: 0.659, blue: 0.349) : .secondary)
VStack(alignment: .leading, spacing: 2) {
Text(file.weekKey).font(.subheadline.weight(.medium))
Text(file.dateRange).font(.caption2).foregroundStyle(.secondary)
}
Spacer()
Text("省 \(file.savedChars) 字").font(.caption2).foregroundStyle(.secondary)
}
.padding(8)
.contentShape(Rectangle())
.onTapGesture {
if selectedFiles.contains(file.fileURL) { selectedFiles.remove(file.fileURL) }
else { selectedFiles.insert(file.fileURL) }
}
.background(AppTheme.controlBackground)
.clipShape(RoundedRectangle(cornerRadius: 8))
}
}
}
HStack {
Button("全选当前") { selectedFiles = Set(displayedFiles.map(\.fileURL)) }
.buttonStyle(.plain).font(.caption)
Button("清空选择") { selectedFiles.removeAll() }
.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
}
}
.padding(12)
.frame(width: 270)
.background(AppTheme.controlBackground)

Divider()

VStack(alignment: .leading, spacing: 10) {
HStack {
Picker("复盘范围", selection: $scope) {
ForEach(RetrospectiveScope.allCases) { Text($0.rawValue).tag($0) }
}
.pickerStyle(.menu)
Spacer()
Button {
Task { await generate() }
} label: {
Label("生成复盘", systemImage: "sparkles")
}
.buttonStyle(.borderedProminent)
.tint(Color(red: 0, green: 0.659, blue: 0.349))
.disabled(store.isGenerating || selectedFiles.isEmpty)
Button("保存复盘") { saveRetrospective() }
.buttonStyle(.bordered)
.disabled(store.retrospectiveText.isEmpty)
}
Text("已选 \(selectedFiles.count) 份周报 · 仅使用剥离 YAML 与聊天附录后的周报正文。")
.font(.caption).foregroundStyle(.secondary)
MarkdownReportView(report: store.retrospectiveText)
}
.padding(12)
.frame(maxWidth: .infinity)
.background(AppTheme.windowBackground)
}
}

private var displayedFiles: [ArchivedWeekFile] {
guard let predicate = filters.first(where: { $0.0 == quickFilter })?.1 else {
if let month = Int(quickFilter) {
return store.archivedWeeks.filter { $0.months.contains(month) }
}
return store.archivedWeeks
}
return store.archivedWeeks.filter(predicate)
}

private func generate() async {
let chosen = store.archivedWeeks.filter { selectedFiles.contains($0.fileURL) }
let original = store.archivedWeeks
store.archivedWeeks = chosen
await store.generateRetrospective(scope: scope)
store.archivedWeeks = original
}

private func saveRetrospective() {
let root = ArchiveService.archiveRoot(settings: store.settings)
let folder = root.appendingPathComponent("复盘汇总", isDirectory: true)
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let f = DateFormatter()
f.dateFormat = "yyyyMMdd-HHmm"
let url = folder.appendingPathComponent("\(scope.rawValue)-\(f.string(from: Date())).md")
try? store.retrospectiveText.write(to: url, atomically: true, encoding: .utf8)
store.statusText = "复盘已保存：\(url.lastPathComponent)"
}
}
