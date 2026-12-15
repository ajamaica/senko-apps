import XCTest
@testable import Senko
final class SkillGitHubSourceTests: XCTestCase {
 func testWebAndRawDocumentAndDirectoryLinks() throws {
  for text in ["github.com/o/r/tree/main/docs", "https://github.com/o/r/blob/main/docs/SKILL.md", "https://raw.githubusercontent.com/o/r/main/docs", "https://raw.githubusercontent.com/o/r/main/docs/SKILL.md"] {
   let source = try XCTUnwrap(SkillGitHubSource(text))
   XCTAssertEqual(source.documentURL.absoluteString, "https://raw.githubusercontent.com/o/r/main/docs/SKILL.md")
   XCTAssertEqual(source.directory, ["docs"])
  }
 }
 func testRejectsUnrelatedHostsCredentialsAndNonRepositoryRoutes() {
  for text in ["https://example.invalid/raw.githubusercontent.com/o/r/main/SKILL.md", "https://raw.githubusercontent.com.evil.invalid/o/r/main", "https://user@github.com/o/r/tree/main", "https://github.com/o/r/issues/1", "ftp://github.com/o/r/tree/main", "https://github.com/o/r", "https://github.com/o/r/tree/main/%2E%2E/secret", "https://github.com/o/r/tree/main/a%2Fb"] {
   XCTAssertNil(SkillGitHubSource(text), text)
  }
 }
 func testBranchAndPathAreEncodedIndependently() throws {
  let source = try XCTUnwrap(SkillGitHubSource("https://github.com/o/r/tree/topic%2Ffeature%26ref%3Dother/a%20b/%E6%8A%80%E8%83%BD"))
  XCTAssertEqual(source.branch, "topic/feature&ref=other")
  let url = source.contentsURL(relativeDirectory: ["scripts"])
  XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "ref", value: source.branch)])
  XCTAssertTrue(url.path.hasSuffix("/a b/技能/scripts"))
  XCTAssertTrue(source.documentURL.absoluteString.contains("topic%2Ffeature%26ref%3Dother"))
 }
 func testRawQueryAndRootDirectoryPreserved() throws {
  let source = try XCTUnwrap(SkillGitHubSource("  https://raw.githubusercontent.com/o/r/main?raw=1  "))
  XCTAssertEqual(source.documentURL.absoluteString, "https://raw.githubusercontent.com/o/r/main/SKILL.md?raw=1")
  XCTAssertEqual(source.directory, [])
 }
 func testDecodedFilenameCannotEscapeOneComponent() {
  for name in ["", ".", "..", "a/b", "a\\b", "a\0b"] { XCTAssertFalse(SkillGitHubSource.isComponent(name)) }
  for name in ["a b", "script.sh", "技能", "a:b"] { XCTAssertTrue(SkillGitHubSource.isComponent(name)) }
 }
}
