/// Work that iOS starts while an app is in the background. Here an app is always in front, so it never starts.
public struct BackgroundTask<Request: Sendable, Response: Sendable>: Sendable {
    let name: String
}
extension BackgroundTask where Request == Void, Response == Void {
    public static func appRefresh(_ identifier: String) -> Self { Self(name: "appRefresh") }
}
extension BackgroundTask where Request == String, Response == Void {
    public static var urlSession: Self { Self(name: "urlSession") }
}
extension BackgroundTask where Request == Void, Response == Void {
    public static func urlSession(_ identifier: String) -> Self { Self(name: "urlSession") }
}
extension Scene {
    public func backgroundTask<Request, Response>(_ task: BackgroundTask<Request, Response>,
                                                  action: @escaping @Sendable (Request) async -> Response) -> some Scene {
        SideEffects.ignore("backgroundTask(.\(task.name))")
        return self
    }
}
