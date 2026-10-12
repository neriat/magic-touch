import ConfigModel
import Testing

@testable import MTCtlCore

/// The performance budgets of docs/11 §6, checked in the (Debug) test build with the CI limit:
/// `process(frame)` with 50 rules must stay under 1 ms at p99. The Release numbers come from
/// `mtctl bench` built with `-c release`.
@Suite("Bench")
struct BenchTests {
    @Test("the bench config has the requested number of rules")
    func benchConfig() {
        let config = BenchCommand.benchConfig(rules: 50)
        #expect(config.rules.count == 50)
        #expect(Set(config.rules.map(\.profileID)).count == 1)
    }

    @Test("engine process(frame) p99 with 50 rules stays under the CI limit of 1 ms")
    func engineBudget() async {
        let result = await BenchCommand.engine(rules: 50, frames: 4000)
        #expect(result.samples == 4000)
        #expect(result.p99 < 1000, "p99 \(result.p99) µs")
    }

    @Test("the event tap callback body runs and stays well under 1 ms")
    func eventTap() {
        let result = BenchCommand.eventTap(events: 5000)
        #expect(result.samples == 5000)
        #expect(result.p99 < 1000, "p99 \(result.p99) µs")
    }
}
