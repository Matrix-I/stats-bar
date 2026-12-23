import Testing
@testable import StatsBarCore

@Suite("Power state")
struct PowerStateTests {
    @Test("plugged in is not the same as charging")
    func states() {
        func state(_ charging: Bool, _ external: Bool, _ full: Bool) -> PowerState {
            .of(isCharging: charging, externalConnected: external, fullyCharged: full)
        }
        #expect(state(true, true, false) == .charging)
        #expect(state(false, true, true) == .full)
        #expect(state(true, true, true) == .full)          // full wins over a lingering charging flag
        #expect(state(false, true, false) == .notCharging) // held at a charge limit
        #expect(state(false, false, false) == .onBattery)
        #expect(state(false, false, true) == .onBattery)   // just unplugged while still marked full
    }

    @Test("each state is spoken in the battery view's words")
    func spoken() {
        #expect(PowerState.full.spoken == "fully charged")
        #expect(PowerState.charging.spoken == "charging")
        #expect(PowerState.notCharging.spoken == "plugged in, not charging")
        #expect(PowerState.onBattery.spoken == "on battery")
    }

    @Test("a phone that is charging says so even when it reports full, as its status row does")
    func phoneStates() {
        func state(_ charging: Bool, _ external: Bool, _ full: Bool) -> PowerState {
            .ofPhone(isCharging: charging, externalConnected: external, fullyCharged: full)
        }
        #expect(state(true, true, true) == .charging)
        #expect(state(true, false, false) == .charging)
        #expect(state(false, true, true) == .full)
        #expect(state(false, true, false) == .notCharging)
        #expect(state(false, false, true) == .onBattery)
    }
}
