package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ModelEntry

/** The provider's models a voice list may offer: its own entries, in order, without the ones the user hid. */
internal fun voiceProviderEntries(entries: List<ModelEntry>, instanceId: String): List<ModelEntry> =
    entries.filter { it.providerInstanceId == instanceId && !it.isHidden }
