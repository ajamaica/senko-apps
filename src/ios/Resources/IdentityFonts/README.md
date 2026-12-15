# Manrope for native identity

Static 400, 500, and 700 weights copied from Android’s bundled Manrope assets. Glyphs
and metrics are unchanged. The source files retained ExtraLight family and
PostScript names; the iOS copies correct name-table records to Manrope-Regular,
Manrope-Medium, and Manrope-Bold so Core Text registers each weight independently.

Licensed under the included SIL Open Font License. UIAppFonts registers this folder.
SenkoType uses SwiftUI custom fonts relative to semantic Dynamic Type styles.
The wordmark uses the same Bold glyphs, size, and tracking as Android; its compact
size is fixed independently of body text scaling.
