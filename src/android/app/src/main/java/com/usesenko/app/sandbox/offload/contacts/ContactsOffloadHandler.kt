package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject

class ContactsOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(nativeRequest: NativeOffloadRequest): NativeOffloadResult {
        val argv = nativeRequest.argv.drop(1)
        if (argv.isEmpty() || argv.firstOrNull() in setOf("--help", "-h")) return NativeOffloadResult(0, CONTACTS_HELP)
        val parsed = ContactsCommand.parse(argv)
        if (parsed is ContactsCommand.Parse.Invalid) return NativeOffloadResult(2,
            parsed.message + "\n" + if (parsed.unknownSubcommand) CONTACTS_HELP else "")
        val command = (parsed as ContactsCommand.Parse.Ok).request
        val args = OffloadArgs(argv, OffloadOutput.OUTPUT_FLAGS)
        OffloadGate.enforce("contacts", "android-contacts", args, nativeRequest)?.let { return it }
        try {
            ContactsAccess(context).require(command is ContactsCommand.Request.Create ||
                command is ContactsCommand.Request.Update || command is ContactsCommand.Request.Delete)?.let { return it }
            val store = ContactsStore(context.contentResolver)
            val result = when (command) {
                is ContactsCommand.Request.ListAll -> contactsJson(store.list(command.max))
                is ContactsCommand.Request.Search -> {
                    val found = store.search(command.query, command.max)
                    if (found.length() == 0) NativeOffloadResult(0, "No contacts found matching '${command.query}'.\n") else contactsJson(found)
                }
                is ContactsCommand.Request.Get -> store.get(command.id)?.let(::contactsJson)
                    ?: NativeOffloadResult(1, "android-contacts: no contact with id=${command.id}\n")
                is ContactsCommand.Request.Delete -> {
                    val deleted = store.delete(command.id)
                    if (deleted == 0) contactsNotFound(command.id) else contactsJson(JSONObject().put("deleted", deleted).put("id", command.id))
                }
                is ContactsCommand.Request.Create -> contactsJson(ContactsWrites(store).create(command.fields))
                is ContactsCommand.Request.Update -> ContactsWrites(store).update(command)
            }
            return result.copy(output = OffloadOutput.formatBody(result.output.trimEnd('\n'), args) + "\n")
        } catch (failure: ContactsQueryUnavailable) {
            return NativeOffloadResult(1, "android-contacts: failed to query contacts\n")
        } catch (failure: SecurityException) {
            return contactsError("contacts_blocked_by_oem", "READ_CONTACTS is granted but the contacts provider refused the query. On MIUI/HyperOS this usually means the user needs to enable Contacts access in the per-app 'Other Permissions' / 'Privacy' panel; on ColorOS/OxygenOS check Phone Manager → Privacy Permissions. Underlying: ${failure.message}", 77)
        } catch (failure: Exception) {
            return contactsError("contacts_provider_error", failure.message ?: failure.toString())
        }
    }
}
internal fun contactsJson(value: Any) = NativeOffloadResult(0, when (value) {
    is JSONObject -> value.toString(2)
    is JSONArray -> value.toString(2)
    else -> value.toString()
} + "\n")
internal fun contactsError(kind: String, message: String, exit: Int = 1) =
    NativeOffloadResult(exit, JSONObject().put("error", kind).put("message", message).toString() + "\n")

internal fun contactsNotFound(id: Long) = NativeOffloadResult(1, JSONObject().put("id", id).put("error", "not_found")
    .put("message", "No contact with id=$id (already deleted, or the OS hides it).").toString() + "\n")
