import XCTest
@testable import Senko
@MainActor final class SkillGitHubDownloaderTests: XCTestCase {
 private var source: SkillGitHubSource { SkillGitHubSource("https://github.com/o/r/tree/main")! }
 private func directory() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); return root
 }
 private func response(_ request: URLRequest, _ data: Data, status: Int = 200) -> (Data, URLResponse) {
  (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
 }
 private func listing(_ items: [[String: Any]]) throws -> Data { try JSONSerialization.data(withJSONObject: items) }
 private func file(_ name: String) -> [String: Any] { ["name": name, "type": "file", "download_url": "https://raw.githubusercontent.com/o/r/main/" + name] }
 func testDepthFirstOrderSkipsOnlyRootDocumentAndKeepsIdenticalFile() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  let bytes = Data("bytes".utf8), existing = root.appendingPathComponent("a")
  try bytes.write(to: existing)
  let date = Date(timeIntervalSince1970: 12); try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: existing.path)
  var requests: [String] = []
  let client = SkillGitHubDownloader(send: { request in
   let url = request.url!; requests.append(url.path)
   if url.host == "api.github.com" {
    XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github.v3+json")
    let items = url.path.hasSuffix("/sub") ? [self.file("SKILL.md")] : [self.file("SKILL.md"), self.file("a"), ["name": "sub", "type": "dir"], self.file("b")]
    return self.response(request, try self.listing(items))
   }
   return self.response(request, bytes)
  })
  let result = await client.siblings(source, destination: root)
  XCTAssertTrue(result.isComplete); XCTAssertEqual(result.filesWritten, 3)
  XCTAssertEqual(requests, ["/repos/o/r/contents", "/o/r/main/a", "/repos/o/r/contents/sub", "/o/r/main/SKILL.md", "/o/r/main/b"])
  XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("sub/SKILL.md")), bytes)
  XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: existing.path)[.modificationDate] as? Date, date)
 }
 func testALinkedSkillFolderIsNeverWrittenInto() async throws {
  // A skill folder the guest replaced with a link, before the runtime refused such links.
  let outside = try directory(), parent = try directory()
  defer { try? FileManager.default.removeItem(at: outside); try? FileManager.default.removeItem(at: parent) }
  let skill = parent.appendingPathComponent("skill")
  try FileManager.default.createSymbolicLink(at: skill, withDestinationURL: outside)
  let client = SkillGitHubDownloader(send: { request in
   if request.url!.host == "api.github.com" { return self.response(request, try self.listing([self.file("a")])) }
   return self.response(request, Data("bytes".utf8))
  }, sleep: {})
  let result = await client.siblings(source, destination: skill)
  XCTAssertEqual(result.filesWritten, 0)
  XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("a").path))
 }
 func testTransientStatusRetriesOnceButPermanentFailureDoesNot() async throws {
  for status in [400, 401, 403, 404, 429, 500, 503] {
   let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
   var calls = 0, sleeps = 0
   let client = SkillGitHubDownloader(send: { request in
    calls += 1
    return self.response(request, Data("[]".utf8), status: calls == 1 ? status : 200)
   }, sleep: { sleeps += 1 })
   let result = await client.siblings(source, destination: root)
   let transient = [403, 429, 500, 503].contains(status)
   XCTAssertEqual(calls, transient ? 2 : 1); XCTAssertEqual(sleeps, transient ? 1 : 0)
   XCTAssertEqual(result.isComplete, transient); XCTAssertEqual(result.filesFailed, 0)
  }
 }
 func testRawFileFailuresCountOnceAfterBothAttempts() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  var rawRequests = 0, sleeps = 0
  let client = SkillGitHubDownloader(send: { request in
   if request.url!.host == "api.github.com" { return self.response(request, try self.listing([self.file("a")])) }
   rawRequests += 1; return self.response(request, Data(), status: 500)
  }, sleep: { sleeps += 1 })
  let result = await client.siblings(source, destination: root)
  XCTAssertEqual(rawRequests, 2); XCTAssertEqual(sleeps, 1); XCTAssertEqual(result.filesWritten, 0); XCTAssertEqual(result.filesFailed, 1)
 }
 func testNetworkAndNonHTTPResponsesRetry() async throws {
  for network in [false, true] {
   let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
   var calls = 0
   let client = SkillGitHubDownloader(send: { request in
    calls += 1
    if calls == 1 {
     if network { throw URLError(.timedOut) }
     return (Data(), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
    }
    return self.response(request, Data("[]".utf8))
   }, sleep: {})
   let result = await client.siblings(source, destination: root)
   XCTAssertTrue(result.isComplete); XCTAssertEqual(calls, 2)
  }
 }
 func testDocumentUsesOneAttemptAndRequiresHTTP200() async throws {
  for status in [200, 201, 403, 500] {
   var calls = 0
   let client = SkillGitHubDownloader(send: { request in calls += 1; return self.response(request, Data("body".utf8), status: status) }, sleep: { XCTFail("preflight must not retry") })
   do { let data = try await client.document(source); XCTAssertEqual(status, 200); XCTAssertEqual(data, Data("body".utf8)) }
   catch { XCTAssertNotEqual(status, 200) }
   XCTAssertEqual(calls, 1)
  }
 }
 func testFailedWriteIsIncompleteAndDoesNotClaimSuccess() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  let blocked = root.appendingPathComponent("blocked"); try Data().write(to: blocked)
  let client = SkillGitHubDownloader(send: { request in
   self.response(request, request.url!.host == "api.github.com" ? try self.listing([self.file("a")]) : Data("bytes".utf8))
  })
  let result = await client.siblings(source, destination: blocked)
  XCTAssertFalse(result.isComplete); XCTAssertEqual(result.filesWritten, 0); XCTAssertEqual(result.filesFailed, 1)
 }
 func testInvalidNamesAndMissingDownloadURLAreFailuresWithoutRequests() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  var requests = 0
  let client = SkillGitHubDownloader(send: { request in
   requests += 1
   return self.response(request, try self.listing([self.file("../escape"), self.file("/absolute"), ["name": "missing", "type": "file"], ["name": "unknown", "type": "symlink"]]))
  })
  let result = await client.siblings(source, destination: root)
  XCTAssertEqual(requests, 1); XCTAssertEqual(result.filesFailed, 3); XCTAssertEqual(result.filesWritten, 0)
 }
 func testMalformedDirectoryAndDepthLimitReportPartialOutcome() async throws {
  for deep in [false, true] {
   let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
   var calls = 0
   let client = SkillGitHubDownloader(send: { request in
    calls += 1
    return self.response(request, deep ? try self.listing([["name": "sub", "type": "dir"]]) : Data("{}".utf8))
   })
   let result = await client.siblings(source, destination: root)
   XCTAssertFalse(result.isComplete); XCTAssertEqual(result.filesFailed, 0); XCTAssertEqual(calls, deep ? 6 : 1)
  }
 }
 func testSupersededResponseCannotWriteOrContinueTraversal() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  var current = true, requests = 0
  let client = SkillGitHubDownloader(send: { request in
   requests += 1
   if request.url!.host == "api.github.com" { return self.response(request, try self.listing([self.file("a"), self.file("b")])) }
   current = false; return self.response(request, Data("stale".utf8))
  })
  let result = await client.siblings(source, destination: root, isCurrent: { current })
  XCTAssertFalse(result.isComplete); XCTAssertEqual(result.filesWritten, 0); XCTAssertEqual(requests, 2)
  XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("a").path))
 }
 func testCancellationDuringRetryStopsFurtherRequests() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  var calls = 0
  let client = SkillGitHubDownloader(send: { request in calls += 1; throw URLError(.timedOut) }, sleep: { throw CancellationError() })
  let result = await client.siblings(source, destination: root)
  XCTAssertEqual(calls, 1); XCTAssertFalse(result.isComplete)
 }
 func testAlreadyCancelledTaskDoesNotStartNetworkOrWrite() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  var calls = 0
  let client = SkillGitHubDownloader(send: { request in calls += 1; return self.response(request, Data("[]".utf8)) })
  let source = self.source
  let task = Task { await client.siblings(source, destination: root) }
  task.cancel()
  let result = await task.value
  XCTAssertEqual(calls, 0); XCTAssertEqual(result.filesWritten, 0); XCTAssertFalse(result.isComplete)
 }
 func testDocumentRejectsNonHTTPResponseEvenWithValidText() async throws {
  let client = SkillGitHubDownloader(send: { request in
   (Data("body".utf8), URLResponse(url: request.url!, mimeType: nil, expectedContentLength: 4, textEncodingName: nil))
  })
  do { _ = try await client.document(source); XCTFail("non-HTTP document must fail") }
  catch SkillGitHubDownloader.Failure.nonHTTP {} catch { XCTFail("\(error)") }
 }
 func testSymlinkDirectoryCannotWriteOutsideDestination() async throws {
  let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
  let inside = root.appendingPathComponent("inside"), outside = root.appendingPathComponent("outside")
  try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
  try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
  try FileManager.default.createSymbolicLink(at: inside.appendingPathComponent("link"), withDestinationURL: outside)
  let client = SkillGitHubDownloader(send: { request in
   if request.url!.host == "api.github.com" {
    return self.response(request, try self.listing(request.url!.path.hasSuffix("/link") ? [self.file("a")] : [["name": "link", "type": "dir"]]))
   }
   return self.response(request, Data("bytes".utf8))
  })
  let result = await client.siblings(source, destination: inside)
  XCTAssertFalse(result.isComplete); XCTAssertEqual(result.filesFailed, 1)
  XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("a").path))
 }
}
