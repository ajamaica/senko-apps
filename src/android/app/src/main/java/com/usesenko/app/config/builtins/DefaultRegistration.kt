package com.usesenko.app.config

import com.usesenko.app.data.repository.ProviderRepository

internal fun registerDefaultBuiltins(r: ConfigRegistry, repo: ProviderRepository) {
    for (primary in listOf(true, false)) {
        val path = if (primary) "defaults.primaryGroup" else "defaults.subGroup"
        r.bindBuiltin(path, { ConfigValue.Str((if (primary) repo.defaultPrimaryGroupId else repo.defaultSubGroupId).orEmpty()) }, {
            val id = it.stringValue().takeIf(String::isNotEmpty)
            if (id != null && repo.group(id) == null) invalidBuiltin("No group with id $id")
            if (primary) repo.defaultPrimaryGroupId = id else repo.defaultSubGroupId = id
        })
    }
    r.bindBuiltin("defaults.agentLoopEntries", { stringList(repo.config.value.agentLoopModelEntryIds) }, {
        val known = repo.config.value.modelEntries.map { entry -> entry.id }.toSet()
        repo.setAgentLoopEntryIds((it as ConfigValue.Arr).value.map { value -> value.stringValue() }.filter { id -> id in known })
    })
    r.bindBuiltin("defaults.agentLoopGroups", { stringList(repo.config.value.agentLoopGroupIds) }, {
        val known = repo.config.value.modelGroups.map { group -> group.id }.toSet()
        repo.setAgentLoopGroupIds((it as ConfigValue.Arr).value.map { value -> value.stringValue() }.filter { id -> id in known })
    })
}
