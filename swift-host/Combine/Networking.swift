import Foundation
@_exported import FoundationNetworking

extension URLSession {
    public func dataTaskPublisher(for url: URL) -> DataTaskPublisher { dataTaskPublisher(for: URLRequest(url: url)) }
    public func dataTaskPublisher(for request: URLRequest) -> DataTaskPublisher {
        DataTaskPublisher(request: request, session: self)
    }

    public struct DataTaskPublisher: Publisher {
        public typealias Output = (data: Data, response: URLResponse)
        public typealias Failure = URLError
        public let request: URLRequest
        public let session: URLSession
        public init(request: URLRequest, session: URLSession) {
            self.request = request
            self.session = session
        }
        /// Starts one request for each subscriber, when it first asks for a value.
        public func receive<S: Subscriber>(subscriber: S) where Failure == S.Failure, Output == S.Input {
            subscriber.receive(subscription: Load(self, subscriber))
        }
    }

    private final class Load<S: Subscriber>: Subscription, CustomStringConvertible, @unchecked Sendable
        where S.Input == DataTaskPublisher.Output, S.Failure == URLError {
        let description = "DataTaskPublisher"
        private let lock = NSLock()
        private var publisher: DataTaskPublisher?
        private var subscriber: S?
        private var task: URLSessionDataTask?
        init(_ publisher: DataTaskPublisher, _ subscriber: S) {
            self.publisher = publisher
            self.subscriber = subscriber
        }
        func request(_ demand: Subscribers.Demand) {
            let publisher = lock.withLock {
                defer { self.publisher = nil }
                return self.publisher
            }
            guard let publisher else { return }
            let handler = Handler { [self] data, response, error in
                guard let subscriber = close() else { return }
                if let error {
                    subscriber.receive(completion: .failure(error as? URLError ?? URLError(.unknown)))
                } else if let response {
                    _ = subscriber.receive((data ?? Data(), response))
                    subscriber.receive(completion: .finished)
                } else {
                    subscriber.receive(completion: .failure(URLError(.unknown)))
                }
            }
            let task = publisher.session.dataTask(with: publisher.request) { handler.run($0, $1, $2) }
            lock.withLock { self.task = task }
            task.resume()
        }
        func cancel() {
            _ = close()
            lock.withLock { task }?.cancel()
        }
        private func close() -> S? {
            lock.withLock {
                defer { subscriber = nil }
                return subscriber
            }
        }
    }
}

private struct Handler: @unchecked Sendable {
    let run: (Data?, URLResponse?, (any Error)?) -> Void
}
