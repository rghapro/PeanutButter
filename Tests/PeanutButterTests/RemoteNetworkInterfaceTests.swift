import XCTest
@testable import PeanutButter

@MainActor
final class RemoteNetworkInterfaceTests: XCTestCase {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suiteName = "com.peanutbutter.tests.remoteInterface.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    private func waitUntil(
        timeout: TimeInterval = 5.0,
        pollIntervalNanoseconds: UInt64 = 25_000_000,
        condition: @escaping () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }

    func testInterfaceSortingPrioritizesEthernetOverWiFiOverVirtual() {
        let utun3 = RemoteNetworkInterface(
            bsdName: "utun3",
            displayName: "VPN / Tunnel",
            ipv4Address: "10.8.0.2",
            isPhysical: false,
            isWiFi: false
        )
        let bridge0 = RemoteNetworkInterface(
            bsdName: "bridge0",
            displayName: "Thunderbolt Bridge",
            ipv4Address: "169.254.1.2",
            isPhysical: false,
            isWiFi: false
        )
        let en0 = RemoteNetworkInterface(
            bsdName: "en0",
            displayName: "Wi-Fi",
            ipv4Address: "192.168.1.50",
            isPhysical: true,
            isWiFi: true
        )
        let en19 = RemoteNetworkInterface(
            bsdName: "en19",
            displayName: "USB 10/100/1000 LAN",
            ipv4Address: "10.0.1.19",
            isPhysical: true,
            isWiFi: false
        )
        let en5 = RemoteNetworkInterface(
            bsdName: "en5",
            displayName: "Thunderbolt Ethernet",
            ipv4Address: "10.0.1.5",
            isPhysical: true,
            isWiFi: false
        )

        let sorted = RemoteControlServer.sortNetworkInterfaces([utun3, bridge0, en0, en19, en5])
        XCTAssertEqual(sorted.map(\.bsdName), ["en5", "en19", "en0", "bridge0", "utun3"])
        XCTAssertEqual(RemoteControlServer.resolveAutomaticURLHost(from: [utun3, bridge0, en0, en19, en5]), "10.0.1.5")
        XCTAssertEqual(RemoteControlServer.resolveAutomaticURLHost(from: []), "localhost")
    }

    func testPreferredInterfacePersistsInUserDefaults() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let usbLan = RemoteNetworkInterface(
            bsdName: "en19",
            displayName: "USB 10/100/1000 LAN",
            ipv4Address: "10.0.1.24",
            isPhysical: true,
            isWiFi: false
        )

        let firstServer = RemoteControlServer(
            engine: nil,
            userDefaults: defaults,
            interfaceProvider: { [usbLan] },
            enablePathMonitor: false
        )
        firstServer.preferredInterfaceName = "en19"
        XCTAssertEqual(firstServer.preferredInterfaceFallbackLabel, "USB 10/100/1000 LAN (en19)")

        let secondServer = RemoteControlServer(
            engine: nil,
            userDefaults: defaults,
            interfaceProvider: { [] },
            enablePathMonitor: false
        )
        XCTAssertEqual(secondServer.preferredInterfaceName, "en19")
        XCTAssertEqual(secondServer.preferredInterfaceFallbackLabel, "USB 10/100/1000 LAN (en19)")

        secondServer.preferredInterfaceName = ""
        XCTAssertEqual(secondServer.preferredInterfaceName, "")
        XCTAssertEqual(secondServer.preferredInterfaceFallbackLabel, "")
    }

    func testLiveStrictBindFallbackOnUnplugAndAutoRebindOnReconnect() async throws {
        let candidates = RemoteControlServer.enumerateNetworkInterfaces().filter { $0.isPhysical }
        guard let realIf = candidates.first else {
            throw XCTSkip("No active physical IPv4 network interface available for live strict bind test.")
        }

        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var simulatedInterfaces: [RemoteNetworkInterface] = [realIf]
        let server = RemoteControlServer(
            engine: nil,
            userDefaults: defaults,
            interfaceProvider: { simulatedInterfaces },
            enablePathMonitor: false
        )
        defer { server.stop() }

        server.preferredInterfaceName = realIf.bsdName
        server.start(preferredPort: 0)

        let boundOK = await waitUntil {
            server.isRunning && server.activeBoundInterfaceName == realIf.bsdName
        }
        XCTAssertTrue(boundOK, "Expected server to bind strictly to \(realIf.bsdName), lastError=\(String(describing: server.lastError))")
        XCTAssertEqual(server.activeBoundInterfaceName, realIf.bsdName)
        XCTAssertFalse(server.isUsingFallbackInterface)
        XCTAssertEqual(server.localURLString, "http://\(realIf.ipv4Address):\(server.port)")

        // Simulate unplugging the selected adapter -> fallback to Automatic
        simulatedInterfaces = []
        server.evaluateNetworkTopologyChange()

        let fallbackOK = await waitUntil {
            server.isRunning && server.isUsingFallbackInterface
        }
        XCTAssertTrue(fallbackOK, "Expected server to fall back to Automatic when \(realIf.bsdName) disconnects.")
        XCTAssertNil(server.activeBoundInterfaceName)
        XCTAssertTrue(server.isUsingFallbackInterface)
        XCTAssertNil(server.lastError)

        // Simulate reconnecting the selected adapter -> auto-rebind strictly
        simulatedInterfaces = [realIf]
        server.evaluateNetworkTopologyChange()

        let rebindOK = await waitUntil {
            server.isRunning && !server.isUsingFallbackInterface && server.activeBoundInterfaceName == realIf.bsdName
        }
        XCTAssertTrue(rebindOK, "Expected server to rebind strictly to \(realIf.bsdName) on reconnect.")
        XCTAssertEqual(server.activeBoundInterfaceName, realIf.bsdName)
        XCTAssertFalse(server.isUsingFallbackInterface)
        XCTAssertEqual(server.localURLString, "http://\(realIf.ipv4Address):\(server.port)")

        server.stop()
        XCTAssertFalse(server.isRunning)
        XCTAssertNil(server.activeBoundInterfaceName)
        XCTAssertFalse(server.isUsingFallbackInterface)
    }
}
