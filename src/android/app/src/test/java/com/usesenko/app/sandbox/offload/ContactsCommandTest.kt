package com.usesenko.app.sandbox.offload

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ContactsCommandTest {
    private fun ok(vararg a: String) = (ContactsCommand.parse(a.toList()) as ContactsCommand.Parse.Ok).request
    private fun invalid(vararg a: String) = ContactsCommand.parse(a.toList()) as ContactsCommand.Parse.Invalid

    @Test fun listDefaultsAndMax() {
        assertEquals(ContactsCommand.Request.ListAll(50), ok("list"))
        assertEquals(ContactsCommand.Request.ListAll(5), ok("list", "--max", "5"))
        assertEquals(ContactsCommand.Request.ListAll(7), ok("list", "-n", "7"))
        assertEquals(ContactsCommand.Request.ListAll(3), ok("list", "--max=3"))
    }

    @Test fun outputFlagsAnywhere() {
        assertEquals(ContactsCommand.Request.ListAll(50), ok("--compact", "list", "-q"))
        assertEquals(ContactsCommand.Request.Search("ana", 20), ok("-q", "search", "ana", "--compact"))
    }

    @Test fun badMaxIsInvalid() {
        invalid("list", "--max", "0")
        invalid("list", "--max", "abc")
        invalid("list", "--max")
    }

    @Test fun searchJoinsWordsAndNeedsQuery() {
        assertEquals(ContactsCommand.Request.Search("Ana Ruiz", 4), ok("search", "Ana", "Ruiz", "--max", "4"))
        invalid("search")
    }

    @Test fun idCommands() {
        assertEquals(ContactsCommand.Request.Get(12), ok("get", "12"))
        assertEquals(ContactsCommand.Request.Delete(9), ok("delete", "9"))
        invalid("get")
        invalid("delete", "abc")
    }

    @Test fun createKeepsRepeatedValuesAndAliases() {
        val r = ok("create", "--given", "Ana", "--family=Ruiz", "--phone", "+52 55 1", "--add-phone", "555", "--email", "a@x.mx", "--note", "")
        assertEquals(
            ContactsCommand.Request.Create(
                ContactsCommand.Fields(given = "Ana", family = "Ruiz", note = "", phones = listOf("+52 55 1", "555"), emails = listOf("a@x.mx")),
            ),
            r,
        )
    }

    @Test fun createAcceptsOrganizationOnly() {
        assertEquals(ContactsCommand.Request.Create(ContactsCommand.Fields(org = "Taqueria Lupe")), ok("create", "--org", "Taqueria Lupe"))
    }

    @Test fun createNeedsAName() {
        invalid("create", "--phone", "555")
        invalid("create", "--given", "  ")
    }

    @Test fun blankPhoneOrEmailIsInvalid() {
        invalid("create", "--given", "Ana", "--phone", "")
        invalid("update", "3", "--remove-email", " ")
    }

    @Test fun updateParsesChangesAndRemovals() {
        val r = ok("update", "3", "--org", "", "--add-email", "b@x.mx", "--remove-phone", "(55) 1234", "--remove-email", "A@X.MX")
        assertEquals(
            ContactsCommand.Request.Update(
                3,
                ContactsCommand.Fields(org = "", emails = listOf("b@x.mx")),
                ContactsCommand.Removals(phones = listOf("(55) 1234"), emails = listOf("A@X.MX")),
            ),
            r,
        )
    }

    @Test fun updateNeedsIdAndAChange() {
        invalid("update", "--given", "Ana")
        invalid("update", "3")
        invalid("update", "3", "--compact")
    }

    @Test fun lastScalarWins() {
        assertEquals(ContactsCommand.Request.Update(1, ContactsCommand.Fields(given = "B"), ContactsCommand.Removals()), ok("update", "1", "--given", "A", "--given", "B"))
    }

    @Test fun unknownOptionAndSubcommand() {
        assertFalse(invalid("list", "--bogus", "1").unknownSubcommand)
        assertTrue(invalid("frobnicate").unknownSubcommand)
        invalid()
    }

    @Test fun phoneMatchingIgnoresFormatting() {
        assertEquals("525512345678", ContactsCommand.digits("+52 (55) 1234-5678"))
        assertTrue(ContactsCommand.samePhone("+52 55 1234 5678", "525512345678"))
        assertFalse(ContactsCommand.samePhone("", ""))
        assertFalse(ContactsCommand.samePhone("5512345678", "5512345679"))
    }

    @Test fun samePhoneIgnoresCountryCode() {
        assertTrue(ContactsCommand.samePhone("+52 55 1234-5678", "5512345678"))
        assertTrue(ContactsCommand.samePhone("(55) 1234 5678", "+52 55 1234 5678"))
        assertFalse(ContactsCommand.samePhone("1234", "551234"))
        assertFalse(ContactsCommand.samePhone("5512345678", "5512345670"))
    }

    @Test fun phoneSearchMatchesEitherDirection() {
        assertTrue(ContactsCommand.phoneMatches("525512345678", "55 1234 5678"))
        assertTrue(ContactsCommand.phoneMatches("1234", "+52 55 1234 5678"))
        assertFalse(ContactsCommand.phoneMatches("999", "55 1234 5678"))
        assertFalse(ContactsCommand.phoneMatches("525512345678", "5678"))
    }

    @Test fun shortDigitQueriesDoNotMatchPhones() {
        assertNull(ContactsCommand.searchDigits("Al 12"))
        assertEquals("1234", ContactsCommand.searchDigits("12-34"))
    }

    @Test fun emailMatchingIgnoresCaseAndSpaces() {
        assertTrue(ContactsCommand.sameEmail(" Ana@X.mx", "ana@x.MX "))
        assertFalse(ContactsCommand.sameEmail("ana@x.mx", "ana@y.mx"))
    }

    @Test fun birthdayFormats() {
        assertEquals("1990-05-21", ContactsCommand.birthday("1990-05-21"))
        assertEquals("--05-21", ContactsCommand.birthday("--05-21"))
        assertEquals("1990-05-21", ContactsCommand.birthday("1990-05-21T00:00:00.000Z"))
        assertNull(ContactsCommand.birthday("May 21"))
    }

    @Test fun singleLineJoinsAddressLines() {
        assertEquals("Av. Reforma 222, Juárez, CDMX", ContactsCommand.singleLine("Av. Reforma 222\n Juárez\n\nCDMX "))
    }

    @Test fun textMatchingIgnoresAccentsAndCase() {
        assertTrue(ContactsCommand.textMatches("jose", "José Pérez"))
        assertTrue(ContactsCommand.textMatches("JOSÉ", "jose perez"))
        assertTrue(ContactsCommand.textMatches("perez", "José Pérez"))
        assertFalse(ContactsCommand.textMatches("ana", "José Pérez"))
    }
}
