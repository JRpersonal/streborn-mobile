import XCTest

@testable import Runner

final class CrashTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }

  override func tearDownWithError() throws {
    // The catcher is one per process: give it its own file back.
    CrashReports.shared.clear()
    try? FileManager.default.removeItem(at: folder)
  }

  func testARunThatWroteAReportLeavesItForTheNextStart() throws {
    let reports = CrashReports(folder: folder)
    reports.collect()
    XCTAssertNil(reports.pending)
    let current = folder.appendingPathComponent("current.txt")
    STRCrashCatcherInstall(current.path, "app: 1.0.0 (1)\n")
    STRCrashCatcherWriteSample()

    let next = CrashReports(folder: folder)
    next.collect()
    let text = try XCTUnwrap(next.pending)
    print(text)
    XCTAssertTrue(text.hasPrefix("app: 1.0.0 (1)\ntime: "))
    XCTAssertTrue(text.contains("\nthread: main\n"))
    XCTAssertNotNil(text.range(of: #"RunnerTests \+0x[0-9a-f]+\n"#, options: .regularExpression))
    XCTAssertNotNil(text.range(of: #"XCTestCore [0-9a-f]{32}\n"#, options: .regularExpression))
    XCTAssertNil(text.range(of: #"(?m)^\? "#, options: .regularExpression))

    next.clear()
    XCTAssertNil(next.pending)
    XCTAssertNil(CrashReports(folder: folder).pending)
  }

  func testReadsTheCrashedThreadFromMetricKit() {
    let json = """
      {"callStackPerThread": true, "callStacks": [
        {"threadAttributed": false, "callStackRootFrames": [{"binaryName": "Other"}]},
        {"threadAttributed": true, "callStackRootFrames": [
          {"binaryName": "libsystem_kernel.dylib", "offsetIntoBinaryTextSegment": 31,
           "binaryUUID": "70B89F27-1634-3580-A695-57CDB41D7743",
           "subFrames": [{"binaryName": "Flutter", "offsetIntoBinaryTextSegment": 255,
                          "binaryUUID": "70B89F27-1634-3580-A695-57CDB41D7744"}]}]}]}
      """
    XCTAssertEqual(
      CrashReports.stack(Data(json.utf8)),
      """
      stack:
      libsystem_kernel.dylib +0x1f
      Flutter +0xff
      images:
      libsystem_kernel.dylib 70b89f2716343580a69557cdb41d7743
      Flutter 70b89f2716343580a69557cdb41d7744

      """)
    XCTAssertEqual(CrashReports.stack(Data("x".utf8)), "stack: none\n")
  }
}
