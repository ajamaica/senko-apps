package com.usesenko.app.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.graphics.Color

/** Semantic colors shared by chat surfaces and controls. */
@Immutable
data class ChatPalette(
    val isDark: Boolean,
    val background: Color,
    val secondaryBg: Color,
    val inputBg: Color,
    val inputIconBg: Color,
    val inputIconBorder: Color,
    val inputBorder: Color,
    val primaryText: Color,
    val secondaryText: Color,
    val tertiaryText: Color,
    val disabledText: Color,
    val userBubble: Color,
    val toolBg: Color,
    val toolBorder: Color,
    val toolCapsuleBg: Color,
    val separator: Color,
    val sendButton: Color,
    val sendButtonDisabled: Color,
    val codeBlockBg: Color,
    val codeBlockText: Color,
    val inlineCodeBg: Color,
    val inlineCodeText: Color,
    val link: Color,
    val blockquoteBar: Color,
    val thinking: Color,
    val warningBg: Color,
    val warningText: Color,
    val tableBorder: Color,
    val inputShadow: Color,
    val thumbnailBorder: Color,
    val sheetHeaderBg: Color,
    val sheetHeaderBorder: Color,
    val fabAccent: Color,
)

private fun chatPalette(dark: Boolean): ChatPalette {
    fun tone(day: Long, night: Long) = Color(if (dark) night else day)
    return ChatPalette(
        isDark = dark,
        background = tone(0xFFF7F3E9, 0xFF201E1A),
        secondaryBg = tone(0xFFFFFCF6, 0xFF292620),
        inputBg = tone(0xFFFFFCF6, 0xFF292620),
        inputIconBg = tone(0xFFFFFCF6, 0xFF292620),
        inputIconBorder = tone(0xFFDED5C4, 0xFF534A3F),
        inputBorder = tone(0xFFDED5C4, 0xFF534A3F),
        primaryText = tone(0xFF332F27, 0xFFF2EADF),
        secondaryText = tone(0xFF756A59, 0xFFC0B5A6),
        tertiaryText = tone(0xFF756A59, 0xFFC0B5A6),
        disabledText = tone(0x2E3C3C43, 0x2EEBEBF5),
        userBubble = tone(0xFFEFE8DC, 0xFF35312A),
        toolBg = tone(0xFFFFFCF6, 0xFF292620),
        toolBorder = tone(0xFFDED5C4, 0xFF534A3F),
        toolCapsuleBg = tone(0xFFFFFCF6, 0xFF292620),
        separator = tone(0xFFDED5C4, 0xFF534A3F),
        sendButton = tone(0xFFAA421D, 0xFFFFAB7D),
        sendButtonDisabled = tone(0x59AA421D, 0x59FFAB7D),
        codeBlockBg = tone(0xFF201E1A, 0xFF201E1A),
        codeBlockText = tone(0xFFE6D9C4, 0xFFE6D9C4),
        inlineCodeBg = tone(0xFFEFE8DC, 0xFF35312A),
        inlineCodeText = tone(0xFFAA421D, 0xFFFFAB7D),
        link = tone(0xFFAA421D, 0xFFFFAB7D),
        blockquoteBar = tone(0x80FF9500, 0x80FF9F0A),
        thinking = tone(0xFFAA421D, 0xFFFFAB7D),
        warningBg = tone(0x14FF9500, 0x14FF9F0A),
        warningText = tone(0xFF756A59, 0xFFC0B5A6),
        tableBorder = tone(0xFFDED5C4, 0xFF534A3F),
        inputShadow = tone(0x00000000, 0x80000000),
        thumbnailBorder = tone(0xFFDED5C4, 0xFF534A3F),
        sheetHeaderBg = tone(0xFFFFFCF6, 0xFF292620),
        sheetHeaderBorder = tone(0xFFDED5C4, 0xFF534A3F),
        fabAccent = tone(0xFFB7AF96, 0xFF504C42),
    )
}

val LightChatPalette = chatPalette(dark = false)
val DarkChatPalette = chatPalette(dark = true)
val LocalChatPalette = compositionLocalOf { LightChatPalette }

val ChatColors: ChatPalette
    @Composable
    @ReadOnlyComposable
    get() = LocalChatPalette.current
