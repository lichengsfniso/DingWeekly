import DingWeeklyCore
import SwiftUI
import Combine

/// 不依赖 Xcode SwiftUI 宏插件的轻量 @MyState 等价属性包装器（供仅有 Command Line Tools 的环境编译使用）。
/// 语义与 @MyState 一致：视图生命周期内保持可变状态，修改触发重绘，`$` 投影提供 Binding。
@propertyWrapper
struct MyState<Value>: DynamicProperty {
    final class Storage: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: Storage

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: Storage(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(
            get: { box.value },
            set: { newValue in box.value = newValue }
        )
    }
}
