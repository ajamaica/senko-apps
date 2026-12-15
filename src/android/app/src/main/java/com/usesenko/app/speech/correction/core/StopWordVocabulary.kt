package com.usesenko.app.speech.correction

/** Public stop-word vocabulary captured through the baseline API. */
object StopWords {
    val chinese: Set<String> = "一下 一样 一点 一起 不 不过 与 为什么 也 了 什么 今天 他 他们 会 但是 你 你们 做 其实 再 又 反正 只 可以 可能 听 和 哪里 嗯 因为 在 太 她 好的 如果 它 对 就 就是 应该 很 怎么 想 我 我们 或者 所以 才 把 明天 昨天 是 有 没有 然后 现在 用 的 看 给 继续 而且 能 虽然 被 要 让 讲 说 谁 还 这 这个 那 那个 都 需要".split(' ').toSet()
    val english: Set<String> = "a about all also am an and any are as at be been being but by can could did do does done even for from get got had has have he hello her here hi him his how i if in into is it its just let like made make may me might more most must my need no not now of ok okay on one only or our out over please shall she should so some still than thank thanks that the their them then there these they this those to too two up us use used very want was we were what when where which who why will with would yes you your".split(' ').toSet()
    fun contains(term: String): Boolean = term in chinese || term.lowercase(java.util.Locale.ROOT) in english
}
