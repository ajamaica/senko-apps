package com.usesenko.app.ui.chat.text

/**
 * Markdown the chat renderer has to get right, one entry per concern. `§` stands for `$` and `¤` for a tab so the
 * LaTeX samples read naturally inside Kotlin raw strings.
 */
internal object MarkdownCorpus {

    private fun md(s: String) = s.trimIndent().replace('§', '$').replace('¤', '\t')

    val docs: Map<String, String> = linkedMapOf(
        "headings" to md(
            """
            # Title
            ## Second **bold**
            ### Third with `code`
            #### Four
            ##### Five
            ###### Six
            ####### Seven hashes
            #
            #
            Text under headings.
            """,
        ),
        "paragraphs" to md(
            """
            First line of a paragraph
            continues here.

            Second paragraph.


            Third after two blank lines.
               indented continuation
            """,
        ),
        "emphasis" to md(
            """
            Plain **bold** and __bold__ and *italic* and _italic_ and ***both*** and ~~strike~~.
            Nested **bold with *italic* inside** and *italic with **bold** inside*.
            Unclosed **bold and *italic and ~~strike and `code
            Snake_case_identifier and 2*3*4 and a * b * c and ** spaced ** and __init__.
            Escapes: \*not italic\* \_no\_ \`no code\` \\ backslash \# hash.
            Mixed ***bold italic** tail* and **~~bold strike~~** and ~~**strike bold**~~.
            Underscore inside word: foo_bar_baz and file_name.txt
            """,
        ),
        "inline-code" to md(
            """
            Use `ls -la` or `git status` here.
            Code with stars `a**b` and `**` glob and `$` sign.
            Empty `` pair and ```triple``` inline.
            Unclosed `backtick runs to end of line
            next line `closed` here.
            Code next to CJK：放在`Hermes Agent notes.md`和`Senko tutorial.md`旁边。
            """,
        ),
        "links" to md(
            """
            A [link](https://example.com) and [spaced]( https://x.y/z ) and [empty]().
            Image inline ![alt text](https://img/x.png) and ![](https://img/y.png).
            Broken [label](no-close and ![alt](also-broken
            Link with **bold** label [**bold**](https://b) and nested [a [b] c](https://c).
            Bang then link !![x](https://d) and text!.
            """,
        ),
        "lists" to md(
            """
            - one
            - two with **bold**
            * star item
            + plus item

            - after blank continues
              continuation line
              - nested bullet
                - deeper
            - back

            1. first
            2. second
            3) paren
            10. ten

            5. starts at five
            6. six
               nested text
               1. nested number
            """,
        ),
        "task-lists" to md(
            """
            - [ ] todo
            - [x] done
            - [X] done upper
            * [ ] star todo
            - [] not a task
            - [y] not a task either
            """,
        ),
        "code-fences" to md(
            """
            Before.
            ```kotlin
            fun main() {
                println("hi")

                val x = 1
            }
            ```
            Between.
            ```
            no language
            ```
            ``` python  extra words
            print(1)
            ```
                ```indented
                code
                ```
            ~~~
            tilde fence is not a fence for the block parser
            ~~~
            After.
            """,
        ),
        "fence-unterminated" to md(
            """
            Intro paragraph.
            ```js
            const a = 1;
            const b = 2;
            """,
        ),
        "rich-block-fences" to md(
            """
            ```weather {"city":"Lisbon"}```
            ```chart
            {"type":"bar"}
            ```
            ```choices {"options":["a","b"]}
            ```
            """,
        ),
        "tables" to md(
            """
            | Name | Role | Amount |
            |------|:----:|-------:|
            | Alice Smith | Engineer | 1,200 |
            | 张三 | 项目经理 | §5 |
            | | empty first | |
            | pipes | a \| b | `x|y` |
            Trailing text after table.

            no | leading pipe
            --- | ---
            a | b

            | only header |
            |---|

            Not a table | because no separator
            next line
            """,
        ),
        "blockquotes" to md(
            """
            > quoted line
            > second **bold** line
            >
            > - list in quote
            > ```
            > code in quote
            > ```
            >not a quote
            >5 is a comparison
            >= also not
            > > nested quote
            ¤> tab after
            """,
        ),
        "hr-and-media" to md(
            """
            Above rule
            ---
            ***
            ___
            - - -
            Below rule
            ![chart](senko://attachments/chart.png)
            ![clip](senko://attachments/clip.mp4)
            ![song](senko://attachments/song%20one.mp3)
            ![hash](senko://attachments/foo%23China.MOV)
            ![](https://example.com/x.webm?raw=1)
            Here is the video: ![robot](senko://attachments/robot.mp4) and more text.
            Image stays inline: ![pic](senko://attachments/p.jpg) end.
            Two media ![a](a.mp3) mid ![b](b.mkv) tail.
            """,
        ),
        "latex-inline" to md(
            """
            Inline §x§, §n§, §pi§, §abc§ and §x+y§ and §\alpha§ and \(\beta + 1\).
            Price §5 and §10.99, and §x§ after money; cost §5, and §x+y§ here.
            Down §3.78 today and was §336.08 before.
            Bold **§\approx§** and *§x§* and ~~§a§~~ and **\(\gamma\)**.
            Table artifact | §20|§ **3** | and escaped \§ dollar.
            Norm §\|v\|§ and abs §|x|§ and odd §|x§.
            Spaces § x § and §§ and § leading.
            Wide inline §\frac{a}{b}§ and §\begin{pmatrix}1\\2\end{pmatrix}§ promoted.
            Long §a_1 + a_2 + a_3 + a_4 + a_5 + a_6 + a_7§ promoted too.
            Short §\sqrt{2}§ promoted, §x^2§ stays.
            Paren wide \(\sum_{i=1}^{n} i\) promoted.
            """,
        ),
        "latex-display" to md(
            """
            Before display.
            §§E = mc^2§§
            §§
            \int_0^1 x\,dx
            §§
            §§ 1 + 2 = 3
            §§
            \[ a^2 + b^2 = c^2 \]
            \[
            \frac{1}{2}
            \]
            §§ unclosed display math

            Paragraph after unclosed.
            §§ opens
            ```
            §§ inside fence
            ```
            §§ prose §§ mid-line closer plain
            §§ x §§ trailing
            §§
            body with ^ glyph §§ tail
            §§§§
            """,
        ),
        "latex-display-unclosed-bracket" to md(
            """
            \[
            x = 1
            never closed
            """,
        ),
        "cjk-rtl-emoji" to md(
            """
            # 标题：中文
            这是一个段落，包含**粗体**和*斜体*，以及`代码`。第二句！第三句？
            日本語のテキスト、カタカナ、ひらがな。
            한국어 문장입니다.
            مرحبا بالعالم **عريض** و *مائل*.
            שלום עולם [קישור](https://he.example)
            Emoji 👍🏽 family 👨‍👩‍👧 flags 🇵🇹 and **bold 🎉** and `code 🚀`.
            - 列表项一
            - 列表项二 ✅
            | 名称 | 值 |
            |---|---|
            | 苹果 🍎 | 5 |
            """,
        ),
        "mixed-reply" to md(
            """
            Here's a summary of the **results**:

            ## Findings

            1. The first finding uses `foo()`.
            2. The second cites [docs](https://docs.example).

            > Note: values are approximate.

            ```bash
            ./gradlew test
            ```

            | Metric | Value |
            |---|---|
            | p50 | 12ms |

            The formula §e^{i\pi} + 1 = 0§ holds.

            ---

            - [x] shipped
            - [ ] pending
            """,
        ),
        "edge-whitespace" to md(
            """
                leading spaces paragraph
            trailing spaces
            ¤tab start
            line with only spaces follows

            end
            """,
        ),
        "numbers-and-lists-ambiguity" to md(
            """
            2024 was a year.
            3.14 is pi.
            1)no space
            1 space only
            -not a bullet
            +1 for that
            *emphasis* at start
            """,
        ),
    ) + mapOf(
        "long-line" to (
            "Long line " + (1..400).joinToString(" ") { "word$it **b$it** `c$it`" } + " end."
            ),
        "long-paragraph-multiline" to (1..120).joinToString("\n") { i ->
            when (i % 6) {
                0 -> "Line $i with **bold** and `code` and [link](https://e/$i)."
                1 -> "Line $i plain text that keeps going for a while to be long enough."
                2 -> "Line $i has ${'$'}x_$i${'$'} math and *italics*."
                3 -> "Line $i ~~strike~~ and __under__ and an unclosed ** marker"
                4 -> "Line $i closes ** the marker and \\* escapes."
                else -> "Line $i CJK 中文内容，标点。"
            }
        },
        "very-long-table" to buildString {
            append("| # | Name | Notes |\n|---|---|---|\n")
            for (r in 1..60) append("| $r | item $r | **note** `$r` and text |\n")
        }.trimEnd('\n'),
    )

    /**
     * Texts fed through the inline parser on their own (not via a block), covering what a block
     * dump would not reach: leading/trailing markers, and inputs that sit right at the parser's
     * branch boundaries.
     */
    val inlineOnly: List<String> = listOf(
        "", "*", "**", "***", "_", "__", "~~", "`", "``", "```", "$", "$$", "\\", "\\(", "\\)", "[", "]", "![", "[]()",
        "*a*", "**a**", "***a***", "_a_", "__a__", "~~a~~", "`a`", "[a](b)", "![a](b)", "\\(a\\)", "\$a\$",
        "*a", "a*", "**a", "a**", "*a **b** c*", "**a *b* c**", "~~a **b** c~~", "**a ~~b~~ c**",
        "**a `b**c` d**", "`**`", "*`code`*", "**[link](u)**", "*[l](u)*", "~~[l](u)~~",
        "a\nb", "**a\nb**", "*a\nb*", "`a\nb`", "\$a\nb\$", "[a\nb](c)", "[a](b\nc)",
        "\\*x\\*", "\\\\", "\\n", "x\\", "\$5 and \$x\$", "\$x\$5", "\$\$x\$\$", "\$ x\$", "\$x \$",
        "_a_b_", "a_b_c", "*a*b*", "**a**b**", "____", "****", "~~~~", "a~~b", "x**", "**x",
        " pad ", "tab\tand\ttabs", "emoji 👍 **b👍**",
    )

    /** Streaming: every prefix of these is parsed, the way the live tail grows token by token. */
    val streamingDocs: List<String> = listOf("mixed-reply", "latex-display", "tables", "code-fences", "lists", "emphasis", "blockquotes")
}
