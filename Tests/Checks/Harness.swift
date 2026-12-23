import Foundation

// A tiny test harness. The Command Line Tools ship neither XCTest nor the
// Swift Testing macro plugin, so scripts/test.sh compiles these files with
// the app's sources into one executable and runs it.
//
// Each test file defines a `register...Tests()` function that calls
// `test(_:_:)`; main.swift calls them all and then `runAll()`.

struct CheckFailure: Error, CustomStringConvertible {
    let description: String
}

private var registered: [(name: String, body: () async throws -> Void)] = []
private var failures: [String] = []
private var currentTest = ""

/// Registers a test. The body may be async and may throw.
func test(_ name: String, _ body: @escaping () async throws -> Void) {
    registered.append((name, body))
}

/// Records a failure but lets the test continue.
func expect(_ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "",
            file: StaticString = #fileID, line: UInt = #line) {
    if !condition() {
        failures.append("\(currentTest): expectation failed at \(file):\(line) \(message())")
    }
}

func expectEqual<T: Equatable>(_ actual: @autoclosure () throws -> T, _ expected: @autoclosure () -> T,
                               _ message: @autoclosure () -> String = "",
                               file: StaticString = #fileID, line: UInt = #line) {
    do {
        let a = try actual(), e = expected()
        if a != e {
            failures.append("\(currentTest): expected \(e), got \(a) at \(file):\(line) \(message())")
        }
    } catch {
        failures.append("\(currentTest): threw \(error) at \(file):\(line) \(message())")
    }
}

/// Asserts that `body` throws, optionally a specific `UsageError`.
func expectThrows(_ expected: UsageError? = nil, file: StaticString = #fileID, line: UInt = #line,
                  _ body: () async throws -> Void) async {
    do {
        try await body()
        failures.append("\(currentTest): expected an error at \(file):\(line), none was thrown")
    } catch {
        if let expected, (error as? UsageError) != expected {
            failures.append("\(currentTest): expected \(expected), got \(error) at \(file):\(line)")
        }
    }
}

/// Unwraps or fails the current test.
func require<T>(_ value: T?, _ message: String = "", file: StaticString = #fileID, line: UInt = #line) throws -> T {
    guard let value else { throw CheckFailure(description: "required value was nil at \(file):\(line) \(message)") }
    return value
}

/// Reads Tests/Fixtures/<name>. The folder is passed by scripts/test.sh.
func fixture(_ name: String) throws -> Data {
    let dir = ProcessInfo.processInfo.environment["FIXTURES_DIR"] ?? "Tests/Fixtures"
    return try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(name))
}

/// A fresh empty folder for file-based tests; removed when the run ends.
func makeTempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("TrundleChecks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    tempDirectories.append(url)
    return url
}
private var tempDirectories: [URL] = []

/// Fixed reference time so tests don't depend on the clock.
let referenceNow = Date(timeIntervalSince1970: 1_794_412_800)   // 2026-11-11T16:00:00Z

/// Runs every registered test and exits non-zero if any failed.
func runAll() -> Never {
    // The main thread must stay free to run the main actor (tests may await
    // MainActor.run for AppSettings), so it services the main queue instead
    // of blocking on a semaphore. The task ends the process.
    Task {
        for (name, body) in registered {
            currentTest = name
            let before = failures.count
            do {
                try await body()
            } catch {
                failures.append("\(name): threw \(error)")
            }
            print(failures.count == before ? "  ok    \(name)" : "  FAIL  \(name)")
        }
        for url in tempDirectories { try? FileManager.default.removeItem(at: url) }

        print("")
        if failures.isEmpty {
            print("All \(registered.count) tests passed.")
            exit(0)
        }
        for failure in failures { print("✗ \(failure)") }
        print("\(failures.count) failure(s) in \(registered.count) tests.")
        exit(1)
    }
    dispatchMain()
}
