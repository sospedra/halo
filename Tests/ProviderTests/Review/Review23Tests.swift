import Foundation
import HaloClaudeCode
import HaloKit
import XCTest

/// Finding 23: the hook server compared the token with `==`, which stops at the first byte that differs.
final class Review23Tests: XCTestCase {
    /// § Security: a guess that is wrong in its first byte costs as long to check as one wrong in its last byte.
    func test_review23_tokenCheckTakesAsLongWhereverAGuessGoesWrong() {
        let token = String(repeating: "7", count: 1 << 20)
        let wrongFirst = "0" + token.dropFirst()
        let wrongLast = String(token.dropLast()) + "0"
        XCTAssertTrue(TokenCheck.matches(token, token))
        XCTAssertFalse(TokenCheck.matches(wrongFirst, token))
        XCTAssertFalse(TokenCheck.matches(wrongLast, token))
        let ratio = Self.cost(of: wrongFirst, token) / Self.cost(of: wrongLast, token)
        XCTAssertGreaterThan(ratio, 0.25, "a guess wrong in its first byte is rejected sooner")
    }

    /// The shortest of five checks, so a busy moment of the Mac does not count.
    static func cost(of guess: String, _ token: String) -> Duration {
        let clock = ContinuousClock()
        return (0..<5).map { _ in clock.measure { XCTAssertFalse(TokenCheck.matches(guess, token)) } }.min() ?? .zero
    }

    func test_review23_onlyTheExactTokenOpensTheHookServer() async throws {
        let harness = try ProviderHarness()
        try await harness.start()
        let token = harness.token
        let guesses = [String(repeating: "0", count: token.count), String(token.dropLast()), token + "0", "x"]
        for guess in guesses {
            XCTAssertEqual(try harness.http.send("GET", "/h/\(guess)").status, 404, guess)
        }
        XCTAssertEqual(try harness.http.send("GET", "/h/\(token)").status, 200)
        await harness.stop()
    }
}
