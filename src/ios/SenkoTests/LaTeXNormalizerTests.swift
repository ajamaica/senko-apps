import XCTest
@testable import Senko

/// SwiftMath rejects a whole formula when an environment has a column count it does not
/// expect, and the formula then shows as plain text. These pin the rewrites that prevent it.
final class LaTeXNormalizerTests: XCTestCase {
    private let annotated = #"""
    \begin{aligned}
    \nabla\cdot\mathbf{E} &= \rho/\varepsilon_0
    &&\text{(electric charge creates electric field)}\\
    \nabla\cdot\mathbf{B} &= 0
    &&\text{(no magnetic monopoles)}
    \end{aligned}
    """#

    func testTwoColumnEnvironmentIsLeftAlone() {
        let source = #"\begin{aligned} a &= b \\ c &= d \end{aligned}"#
        XCTAssertEqual(LaTeXNormalizer.normalize(source), source)
    }

    func testExtraColumnsJoinTheSecond() {
        XCTAssertEqual(
            LaTeXNormalizer.normalize(#"\begin{aligned} a &= b && \text{why} \\ c &= d \end{aligned}"#),
            #"\begin{aligned} a &= b \qquad  \text{why} \\ c &= d \end{aligned}"#)
        XCTAssertEqual(
            LaTeXNormalizer.normalize(#"\begin{align*} a &= b & c &= d \end{align*}"#),
            #"\begin{aligned} a &= b \qquad  c = d \end{aligned}"#)
    }

    func testSingleColumnGetsAnEmptySecond() {
        XCTAssertEqual(
            LaTeXNormalizer.normalize(#"\begin{aligned} a = b \\ c = d \end{aligned}"#),
            #"\begin{aligned} a = b &\\ c = d \end{aligned}"#)
    }

    func testSeparatorsInsideGroupsAndNestedEnvironmentsDoNotCount() {
        let source = #"\begin{aligned} M &= \begin{pmatrix} 1 & 2 & 3 \\ 4 & 5 & 6 \end{pmatrix} \\ s &= \text{a \& b} \end{aligned}"#
        XCTAssertEqual(LaTeXNormalizer.normalize(source), source)
    }

    func testNestedEnvironmentIsRewritten() {
        XCTAssertEqual(
            LaTeXNormalizer.normalize(#"x = \left\{ \begin{aligned} a &= b && c \end{aligned} \right."#),
            #"x = \left\{ \begin{aligned} a &= b \qquad  c \end{aligned} \right."#)
    }

    func testUnclosedEnvironmentIsLeftAlone() {
        let source = #"\begin{aligned} a &= b && c \\"#
        XCTAssertEqual(LaTeXNormalizer.normalize(source), source)
    }

    func testGatherVariantsUseTheNameSwiftMathKnows() {
        XCTAssertEqual(LaTeXNormalizer.normalize(#"\begin{gathered} a \\ b \end{gathered}"#),
                       #"\begin{gather} a \\ b \end{gather}"#)
        XCTAssertEqual(LaTeXNormalizer.normalize(#"\begin{gather*} a \\ b \end{gather*}"#),
                       #"\begin{gather} a \\ b \end{gather}"#)
    }

    @MainActor
    func testRewrittenFormulasTypeset() {
        let sources = [
            annotated,
            #"\begin{aligned} a = b \\ c = d \end{aligned}"#,
            #"\begin{align} a &= b & c &= d \end{align}"#,
            #"\begin{gathered} a = b \\ c = d \end{gathered}"#,
            #"\begin{gather*} a = b \\ c = d \end{gather*}"#,
        ]
        for source in sources {
            XCTAssertNotNil(SwiftMathRenderer.render(latex: source, displayMode: true), source)
        }
    }
}
