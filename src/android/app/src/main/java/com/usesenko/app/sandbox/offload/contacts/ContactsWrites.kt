package com.usesenko.app.sandbox.offload

import android.content.ContentProviderOperation as Operation
import android.content.ContentUris
import android.provider.ContactsContract
import android.provider.ContactsContract.Data
import android.provider.ContactsContract.RawContacts
import android.provider.ContactsContract.CommonDataKinds.*
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject

internal class ContactsWrites(private val store: ContactsStore) {
    private fun data(mime: String, rawId: Long?): Operation.Builder = Operation.newInsert(Data.CONTENT_URI)
        .withValue(Data.MIMETYPE, mime).apply {
            if (rawId == null) withValueBackReference(Data.RAW_CONTACT_ID, 0) else withValue(Data.RAW_CONTACT_ID, rawId)
        }

    private fun scalarFields(fields: ContactsCommand.Fields): List<Pair<String, Map<String, String?>>> = buildList {
        if (fields.given != null || fields.family != null) add(StructuredName.CONTENT_ITEM_TYPE to buildMap {
            fields.given?.let { put(StructuredName.GIVEN_NAME, it.ifEmpty { null }) }
            fields.family?.let { put(StructuredName.FAMILY_NAME, it.ifEmpty { null }) }
        })
        fields.org?.let { add(Organization.CONTENT_ITEM_TYPE to mapOf(Organization.COMPANY to it.ifEmpty { null })) }
        fields.note?.let { add(Note.CONTENT_ITEM_TYPE to mapOf(Note.NOTE to it.ifEmpty { null })) }
    }

    private fun addValues(builder: Operation.Builder, values: Map<String, String?>): Operation = builder.apply {
        values.forEach { (key, value) -> withValue(key, value) }
    }.build()

    private fun appendNumbers(operations: ArrayList<Operation>, fields: ContactsCommand.Fields, rawId: Long?) {
        fields.phones.forEach { operations.add(data(Phone.CONTENT_ITEM_TYPE, rawId).withValue(Phone.NUMBER, it).withValue(Phone.TYPE, Phone.TYPE_MOBILE).build()) }
        fields.emails.forEach { operations.add(data(Email.CONTENT_ITEM_TYPE, rawId).withValue(Email.ADDRESS, it).withValue(Email.TYPE, Email.TYPE_HOME).build()) }
    }

    fun create(fields: ContactsCommand.Fields): JSONObject {
        val operations = arrayListOf(Operation.newInsert(RawContacts.CONTENT_URI)
            .withValue(RawContacts.ACCOUNT_TYPE, null).withValue(RawContacts.ACCOUNT_NAME, null).build())
        scalarFields(fields).forEach { (mime, values) ->
            val filled = if (mime == StructuredName.CONTENT_ITEM_TYPE) mapOf(StructuredName.GIVEN_NAME to null, StructuredName.FAMILY_NAME to null) + values else values
            operations.add(addValues(data(mime, null), filled))
        }
        appendNumbers(operations, fields, null)
        val results = store.resolver.applyBatch(ContactsContract.AUTHORITY, operations)
        val rawId = ContentUris.parseId(requireNotNull(results.firstOrNull()?.uri))
        val id = store.rows(RawContacts.CONTENT_URI, arrayOf(RawContacts.CONTACT_ID), "_id = ?", arrayOf(rawId.toString())) { it.getLong(0) }.firstOrNull()
            ?: error("new raw contact $rawId has no aggregate contact")
        return store.get(id) ?: error("new contact $id could not be read")
    }

    fun update(command: ContactsCommand.Request.Update): NativeOffloadResult {
        val id = command.id
        val rawId = store.rows(RawContacts.CONTENT_URI, arrayOf(RawContacts._ID), "contact_id = ? AND deleted = 0", arrayOf(id.toString()), "_id ASC") { it.getLong(0) }.firstOrNull()
            ?: return NativeOffloadResult(1, JSONObject().put("id", id).put("error", "not_found")
                .put("message", "No contact with id=$id (already deleted, or the OS hides it).").toString() + "\n")
        val operations = arrayListOf<Operation>()
        scalarFields(command.fields).forEach { (mime, values) ->
            val rows = store.rows(Data.CONTENT_URI, arrayOf(Data._ID, Data._ID), "contact_id = ? AND mimetype = ?", arrayOf(id.toString(), mime)) { it.getLong(0) }
            if (rows.isEmpty()) {
                val filled = if (mime == StructuredName.CONTENT_ITEM_TYPE) mapOf(StructuredName.GIVEN_NAME to null, StructuredName.FAMILY_NAME to null) + values else values
                operations.add(addValues(data(mime, rawId), filled))
            } else operations.add(addValues(Operation.newUpdate(ContentUris.withAppendedId(Data.CONTENT_URI, rows.first())), values))
        }
        fun remove(mime: String, wanted: List<String>, matches: (String, String) -> Boolean): JSONArray {
            val removed = JSONArray()
            if (wanted.isNotEmpty()) store.rows(Data.CONTENT_URI, arrayOf(Data._ID, Data.DATA1), "contact_id = ? AND mimetype = ?", arrayOf(id.toString(), mime)) {
                it.getLong(0) to it.getString(1).orEmpty()
            }.forEach { (row, value) ->
                if (wanted.any { matches(it, value) }) {
                    operations.add(Operation.newDelete(ContentUris.withAppendedId(Data.CONTENT_URI, row)).build())
                    removed.put(value)
                }
            }
            return removed
        }
        val phones = remove(Phone.CONTENT_ITEM_TYPE, command.removals.phones, ContactsCommand::samePhone)
        val emails = remove(Email.CONTENT_ITEM_TYPE, command.removals.emails, ContactsCommand::sameEmail)
        appendNumbers(operations, command.fields, rawId)
        if (operations.isNotEmpty()) store.resolver.applyBatch(ContactsContract.AUTHORITY, operations)
        val result = store.get(id) ?: JSONObject().put("id", id)
        if (command.removals.phones.isNotEmpty() || command.removals.emails.isNotEmpty()) result.put("removed", JSONObject().put("phones", phones).put("emails", emails))
        return contactsJson(result)
    }
}
