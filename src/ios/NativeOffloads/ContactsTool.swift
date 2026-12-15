import Contacts
import Foundation

/// `apple-contacts`: search, read, add, edit and delete contacts. Parsing and
/// serialization live in `ContactsCommand`; this runs the CNContactStore work
/// on the guest thread.
enum ContactsTool {
    static let name = "apple-contacts"

    static let help = """
        apple-contacts - Search, read, add, edit and delete contacts

        USAGE:
          apple-contacts <command> [options]

        COMMANDS:
          list [--max N]              Contacts in name order (default 50)
          search <query> [--max N]    Match name, email, or phone digits (default 20)
          get <id>                    Full contact: phones, emails, given, family,
                                      organization, birthday, addresses
          create                      Add a contact (needs --given, --family or --org)
          update <id>                 Edit a contact
          delete <id>                 Delete a contact (permanent)

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        CREATE / UPDATE OPTIONS:
          --given <name>       Given name ("" clears it on update)
          --family <name>      Family name
          --org <name>         Organization
          --phone <number>     Add a phone (repeatable; same as --add-phone)
          --email <address>    Add an email (repeatable; same as --add-email)
          --remove-phone <n>   Remove phones with the same digits (update)
          --remove-email <a>   Remove emails, case-insensitive (update)
          Notes are not available on iOS.

        OUTPUT:
          list/search: data.contacts[] of {id, name, phones, emails}, data.count
          get/create/update: the full contact. update adds removed{phones, emails}.
          data.access = "limited" when the user shared only some contacts.

        EXAMPLES:
          apple-contacts search ana
          apple-contacts search "55 1234"
          apple-contacts create --given Ana --family Ruiz --phone "+52 55 1234 5678"
          apple-contacts update <id> --remove-phone 5512345678 --add-phone "+52 55 8765 4321"
          apple-contacts delete <id>

        """

    private enum ContactsError: Error { case notFound(String) }

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }

        let args = Array(call.argv.dropFirst())
        let request: ContactsCommand.Request
        switch ContactsCommand.parse(args) {
        case .failure(let error):
            _ = call.help(help)
            return call.usage(args.first(where: { !$0.hasPrefix("-") }) ?? "unknown", error.message)
        case .success(let parsed):
            request = parsed
        }

        let access = authorize()
        switch access {
        case .denied:
            return call.fail(request.action, .authorizationDenied,
                             "Contacts access denied. To grant access, open Settings > Privacy & Security > Contacts and enable Senko.",
                             exit: NativeTool.Exit.authDenied)
        case .unanswered:
            return call.fail(request.action, .authorizationNotDetermined,
                             "The Contacts permission prompt was not answered. Run the command again and ask the user to choose Allow.",
                             exit: NativeTool.Exit.authDenied)
        case .full, .limited:
            break
        }
        do {
            var data = try execute(request, in: CNContactStore())
            if access == .limited { data["access"] = "limited" }
            return call.ok(request.action, data)
        } catch ContactsError.notFound(let id) {
            return call.fail(request.action, .noData, "No contact with id \(id).")
        } catch {
            return call.fail(request.action, .internalError, error.localizedDescription)
        }
    }

    /// Prompts on first use, waiting on the guest thread (never the main thread).
    private static func authorize() -> ContactsCommand.Access {
        var status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            let store = CNContactStore()
            let done = DispatchSemaphore(value: 0)
            store.requestAccess(for: .contacts) { _, _ in done.signal() }
            _ = NativeTool.wait(done, seconds: 120)
            withExtendedLifetime(store) {}
            status = CNContactStore.authorizationStatus(for: .contacts)
        }
        return ContactsCommand.access(for: status)
    }

    private static func execute(_ request: ContactsCommand.Request, in store: CNContactStore) throws -> [String: Any] {
        switch request {
        case .list(let max):
            return page(try fetchContacts(store, max: max))
        case .search(let query, let max):
            return page(try fetchContacts(store, max: max) {
                ContactsCommand.matches(query, name: ContactsCommand.displayName($0),
                                        phones: $0.phoneNumbers.map(\.value.stringValue),
                                        emails: $0.emailAddresses.map { $0.value as String })
            })
        case .get(let id):
            return ContactsCommand.detail(try fetch(id, store))
        case .create(let fields):
            let contact = CNMutableContact()
            ContactsCommand.apply(fields, removals: .init(), to: contact)
            let save = CNSaveRequest()
            save.add(contact, toContainerWithIdentifier: nil)
            try store.execute(save)
            return ContactsCommand.detail(try fetch(contact.identifier, store))
        case .update(let id, let fields, let removals):
            guard let contact = try fetch(id, store).mutableCopy() as? CNMutableContact else { throw ContactsError.notFound(id) }
            let removed = ContactsCommand.apply(fields, removals: removals, to: contact)
            let save = CNSaveRequest()
            save.update(contact)
            try store.execute(save)
            var detail = ContactsCommand.detail(try fetch(id, store))
            if !removals.phones.isEmpty || !removals.emails.isEmpty {
                detail["removed"] = ["phones": removed.phones, "emails": removed.emails]
            }
            return detail
        case .delete(let id):
            guard let contact = try fetch(id, store).mutableCopy() as? CNMutableContact else { throw ContactsError.notFound(id) }
            let save = CNSaveRequest()
            save.delete(contact)
            try store.execute(save)
            return ["id": id, "deleted": true]
        }
    }

    private static func page(_ contacts: [CNContact]) -> [String: Any] {
        ["contacts": contacts.map(ContactsCommand.summary), "count": contacts.count]
    }

    /// Contacts in the user's sort order that pass `include`, stopping once `max` are found.
    private static func fetchContacts(_ store: CNContactStore, max: Int,
                                      where include: (CNContact) -> Bool = { _ in true }) throws -> [CNContact] {
        let request = CNContactFetchRequest(keysToFetch: ContactsCommand.summaryKeys)
        request.sortOrder = .userDefault
        var contacts: [CNContact] = []
        try store.enumerateContacts(with: request) { contact, stop in
            guard include(contact) else { return }
            contacts.append(contact)
            if contacts.count >= max { stop.pointee = true }
        }
        return contacts
    }

    private static func fetch(_ id: String, _ store: CNContactStore) throws -> CNContact {
        do {
            return try store.unifiedContact(withIdentifier: id, keysToFetch: ContactsCommand.detailKeys)
        } catch let error as CNError where error.code == .recordDoesNotExist {
            throw ContactsError.notFound(id)
        }
    }
}
