import HealthKit
import SwiftUI

@main struct HealthQueries: App {
    @State private var failures = 0

    var body: some Scene {
        WindowGroup {
            VStack {
                Text("Unavailable: \(failures)")
                Button("Check store") {
                    let store = HKHealthStore()
                    let start = Date()
                    let walk = HKWorkout(activityType: .walking, start: start, end: start.addingTimeInterval(120),
                                         totalDistance: HKQuantity(unit: .meter(), doubleValue: 150))
                    precondition(walk.duration == 120 && walk.totalDistance?.doubleValue(for: .meter()) == 150)
                    precondition(walk.workoutActivityType.rawValue == 52 && walk.sampleType == HKObjectType.workoutType())
                    let steps = HKQuantityType(.stepCount)
                    store.execute(HKAnchoredObjectQuery(type: HKSeriesType.workoutRoute(),
                                                        predicate: HKQuery.predicateForObjects(from: walk),
                                                        anchor: nil, limit: HKObjectQueryNoLimit) { _, samples, deleted, anchor, error in
                        precondition(samples == nil && deleted == nil && anchor == nil)
                        unavailable(error)
                    })
                    store.execute(HKStatisticsQuery(quantityType: steps, quantitySamplePredicate: nil,
                                                    options: .cumulativeSum) { _, stats, error in
                        precondition(stats == nil)
                        unavailable(error)
                    })
                    let daily = HKStatisticsCollectionQuery(quantityType: steps, quantitySamplePredicate: nil,
                                                            options: .cumulativeSum, anchorDate: start,
                                                            intervalComponents: DateComponents(day: 1))
                    daily.initialResultsHandler = { _, collection, error in
                        precondition(collection == nil)
                        unavailable(error)
                    }
                    store.execute(daily)
                    store.execute(HKObserverQuery(sampleType: steps, predicate: nil) { _, done, error in
                        done()
                        unavailable(error)
                    })
                    store.enableBackgroundDelivery(for: steps, frequency: .immediate) { success, error in
                        precondition(!success)
                        unavailable(error)
                    }
                    Task {
                        do {
                            _ = try await store.statusForAuthorizationRequest(toShare: [], read: [steps])
                        } catch { unavailable(error) }
                        let route = HKWorkoutRouteBuilder(healthStore: store, device: nil)
                        do { try await route.insertRouteData([]) } catch { unavailable(error) }
                        do { _ = try await route.finishRoute(with: walk, metadata: nil) } catch { unavailable(error) }
                    }
                }
            }
        }
    }

    private func unavailable(_ error: Error?) {
        precondition((error as? HKError)?.code == .errorHealthDataUnavailable)
        failures += 1
    }
}
