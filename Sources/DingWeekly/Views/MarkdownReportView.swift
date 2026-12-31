import DingWeeklyCore
import SwiftUI
import AppKit

/// 原生 Markdown 纸面排版 / 源码双模式视图
struct MarkdownReportView: View {
let report: String
var onEditAndSave: ((String) -> Void)? = nil
var fileURL: URL? = nil
@MyState private var showSource = false
@MyState private var editable = ""
@MyState private var copied = false

var body: some View {
VStack(alignment: .leading, spacing: 10) {
HStack {
Text("周报草稿").font(.headline)
Spacer()
if let fileURL, !fileURL.path.isEmpty {
Button("回写归档") {
onEditAndSave?(editable.isEmpty ? report : editable)
}
.buttonStyle(.bordered)
.controlSize(.small)
.help(fileURL.lastPathComponent)
}
Button(showSource ? "纸面预览" : "查看源码") { showSource.toggle() }
.buttonStyle(.bordered)
.controlSize(.small)
Button {
NSPasteboard.general.clearContents()
NSPasteboard.general.setString(report, forType: .string)
copied = true
Task { try? await Task.sleep(nanoseconds: 1_200_000_000); copied = false }
} label: {
Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
}
.buttonStyle(.bordered)
.controlSize(.small)
}
ScrollView {
if showSource {
TextEditor(text: $editable)
.font(.system(.body, design: .monospaced))
.onAppear { editable = report }
.onChange(of: report) { _, newValue in editable = newValue }
.padding(10)
.background(AppTheme.controlBackground)
.clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
} else if let attributed = try? AttributedString(markdown: report) {
Text(attributed)
.font(.body)
.frame(maxWidth: .infinity, alignment: .leading)
.padding(16)
.textSelection(.enabled)
} else {
Text(report).font(.body).textSelection(.enabled).padding(16)
}
}
}
}
}
