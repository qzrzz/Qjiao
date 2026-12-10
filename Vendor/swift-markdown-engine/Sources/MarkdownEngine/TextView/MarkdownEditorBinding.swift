/// Closure-backed value shared by the editor and its AppKit embedder.
@propertyWrapper
public struct MarkdownEditorBinding<Value> {
    private let read: () -> Value
    private let write: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        read = get
        write = set
    }

    public var wrappedValue: Value {
        get { read() }
        nonmutating set { write(newValue) }
    }
    public var projectedValue: Self { self }

    public static func constant(_ value: Value) -> Self {
        Self(get: { value }, set: { _ in })
    }
}
