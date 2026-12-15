package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.EnvVarRepository

/** A variable's name as the form holds it while it is typed: upper-cased, with no white space. */
internal fun envVarNameAsTyped(text: String): String = text.filterNot(Char::isWhitespace).uppercase()

/** Whether [value] is stored as it is: the repository keeps printable ASCII and tabs only. */
internal fun envVarValueIsStoredWhole(value: String): Boolean = EnvVarRepository.storedForm(value) == value
