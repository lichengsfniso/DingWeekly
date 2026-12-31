import DingWeeklyCore
import SwiftUI
import AppKit

/// 动态语义色板：使用系统语义色，天然兼容浅色 / 深色模式
enum AppTheme {
static var windowBackground: Color { Color(NSColor.windowBackgroundColor) }
static var controlBackground: Color { Color(NSColor.controlBackgroundColor) }
static var secondaryBackground: Color { Color(NSColor.controlAccentColor).opacity(0.08) }
static var separator: Color { Color(NSColor.separatorColor) }
static var primaryText: Color { .primary }
static var secondaryText: Color { .secondary }
static var accent: Color { .accentColor }
static var success: Color { Color(nsColor: .systemGreen) }
static var warning: Color { Color(nsColor: .systemOrange) }
static var danger: Color { Color(nsColor: .systemRed) }
static var cornerRadius: CGFloat { 10 }
static var compactSpacing: CGFloat { 8 }
static var regularSpacing: CGFloat { 14 }
}

struct SectionCard<Content: View>: View {
let title: String
let subtitle: String?
@ViewBuilder var content: Content

init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
self.title = title
self.subtitle = subtitle
self.content = content()
}

var body: some View {
VStack(alignment: .leading, spacing: 10) {
HStack(alignment: .firstTextBaseline) {
Text(title).font(.headline)
if let subtitle {
Text(subtitle).font(.caption).foregroundStyle(.secondary)
}
Spacer()
}
content
}
.padding(14)
.background(AppTheme.controlBackground)
.overlay(RoundedRectangle(cornerRadius: AppTheme.cornerRadius).stroke(AppTheme.separator, lineWidth: 1))
.clipShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
}
}

struct StatusBadge: View {
let text: String
let color: Color
var body: some View {
Text(text)
.font(.caption2.weight(.semibold))
.foregroundStyle(color)
.padding(.horizontal, 7)
.padding(.vertical, 3)
.background(color.opacity(0.12), in: Capsule())
}
}
