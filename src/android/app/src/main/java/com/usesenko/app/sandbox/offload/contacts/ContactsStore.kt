package com.usesenko.app.sandbox.offload

import android.content.ContentResolver
import android.database.Cursor
import android.net.Uri
import android.provider.ContactsContract.Contacts
import android.provider.ContactsContract.RawContacts
import android.provider.ContactsContract.Data
import android.provider.ContactsContract.CommonDataKinds.*
import org.json.JSONArray
import org.json.JSONObject

internal class ContactsStore(val resolver: ContentResolver) {
    fun <T> rows(uri: Uri, columns: Array<String>, where: String? = null, args: Array<String>? = null,
                 sort: String? = null, read: (Cursor) -> T): List<T> =
        resolver.query(uri, columns, where, args, sort)?.use { cursor ->
            buildList { while (cursor.moveToNext()) add(read(cursor)) }
        }.orEmpty()

    private fun values(uri: Uri, id: Long): JSONArray = JSONArray(rows(uri, arrayOf(Data.DATA1),
        "contact_id = ?", arrayOf(id.toString())) { it.getString(0).orEmpty() })

    fun list(max: Int, where: String? = null, args: Array<String>? = null, sort: String? = "display_name ASC"): JSONArray {
        val out = JSONArray()
        resolver.query(Contacts.CONTENT_URI, arrayOf(Contacts._ID, Contacts.DISPLAY_NAME, Contacts.HAS_PHONE_NUMBER), where, args, sort)?.use { cursor ->
            while (out.length() < max && cursor.moveToNext()) {
                val id = cursor.getLong(0)
                val contact = JSONObject().put("id", id).put("name", cursor.getString(1).orEmpty())
                if (cursor.getInt(2) != 0) values(Phone.CONTENT_URI, id).let { if (it.length() > 0) contact.put("phones", it) }
                values(Email.CONTENT_URI, id).let { if (it.length() > 0) contact.put("emails", it) }
                out.put(contact)
            }
        } ?: throw ContactsQueryUnavailable()
        return out
    }

    fun get(id: Long): JSONObject? {
        val result = try { list(1, "_id = ?", arrayOf(id.toString()), null).optJSONObject(0) } catch (_: ContactsQueryUnavailable) { null } ?: return null
        val addresses = JSONArray()
        rows(Data.CONTENT_URI, arrayOf(Data.MIMETYPE, Data.DATA1, Data.DATA2, Data.DATA3), "contact_id = ?", arrayOf(id.toString())) { cursor ->
            val value = cursor.getString(1)
            fun field(name: String, text: String?) { if (!text.isNullOrBlank()) result.put(name, text.trim()) }
            when (cursor.getString(0)) {
                StructuredName.CONTENT_ITEM_TYPE -> { field("given", cursor.getString(2)); field("family", cursor.getString(3)) }
                Organization.CONTENT_ITEM_TYPE -> field("organization", value)
                Note.CONTENT_ITEM_TYPE -> field("note", value)
                Event.CONTENT_ITEM_TYPE -> if (cursor.getInt(2) == Event.TYPE_BIRTHDAY && value != null) field("birthday", ContactsCommand.birthday(value))
                StructuredPostal.CONTENT_ITEM_TYPE -> if (!value.isNullOrBlank()) addresses.put(ContactsCommand.singleLine(value))
            }
        }
        if (addresses.length() > 0) result.put("addresses", addresses)
        return result
    }

    fun search(query: String, max: Int): JSONArray {
        val ids = linkedSetOf<Long>()
        rows(Contacts.CONTENT_URI, arrayOf(Contacts._ID, Contacts.DISPLAY_NAME)) {
            if (ContactsCommand.textMatches(query, it.getString(1).orEmpty())) ids.add(it.getLong(0))
        }
        rows(Email.CONTENT_URI, arrayOf(Email.CONTACT_ID, Email.ADDRESS)) {
            if (ContactsCommand.textMatches(query, it.getString(1).orEmpty())) ids.add(it.getLong(0))
        }
        ContactsCommand.searchDigits(query)?.let { digits ->
            rows(Phone.CONTENT_URI, arrayOf(Phone.CONTACT_ID, Phone.NUMBER)) {
                if (ContactsCommand.phoneMatches(digits, it.getString(1).orEmpty())) ids.add(it.getLong(0))
            }
        }
        return if (ids.isEmpty()) JSONArray() else list(max, "_id IN (${ids.joinToString(",")})")
    }

    fun delete(id: Long): Int {
        val deleted = resolver.delete(Contacts.CONTENT_URI, "_id = ?", arrayOf(id.toString()))
        return if (deleted > 0) deleted else resolver.delete(RawContacts.CONTENT_URI, "contact_id = ?", arrayOf(id.toString()))
    }
}

internal class ContactsQueryUnavailable : Exception()
