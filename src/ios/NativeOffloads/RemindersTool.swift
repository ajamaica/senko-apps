import Foundation

/// `apple-reminders`: query and manage reminders. The work is CalendarTool's
/// reminder subcommands, which report `tool: "apple-calendar"` and print
/// apple-calendar's help on argument errors, exactly as before the Swift port.
enum RemindersTool {
    static let name = "apple-reminders"

    static let help = """
        apple-reminders - Query and manage iOS reminders

        USAGE:
          apple-reminders <command> [options]

        COMMANDS:
          list        List reminders
          create      Create a new reminder
          update      Update an existing reminder
          complete    Mark a reminder as completed
          delete      Delete a reminder

        OPTIONS FOR EVERY COMMAND:
          --help, -h           Print this help and exit with status 0; runs nothing else
          --compact            Print the JSON on one line, not indented with sorted keys
          -q, --quiet          Print only "data" ({} if none); on failure only "error"

        LIST OPTIONS:
          --completed          Show only completed reminders
          --incomplete         Show only incomplete reminders
          --list <name>        Filter by reminder list name
          --limit <N>          Maximum number of results
          --block              Add checklist_block, a ```checklist card the user can tick
                               (ticks run `complete`). Paste it verbatim. Tip: --incomplete.

        CREATE OPTIONS:
          --title <title>      Reminder title (required)
          --due <datetime>     Due date (ISO 8601 or relative)
          --list <name>        Reminder list name
          --priority <0-9>     Priority level
          --notes <text>       Reminder notes
          --parent-id <id>     (Unsupported) Subtasks have no public EventKit API
                               on iOS through 26.5; passing this returns an error.

        RECURRENCE OPTIONS (create/update) — a repeating reminder:
          --recur <freq>       daily, weekly, monthly, or yearly.
                               Requires a due date (--due, or an existing one).
          --recur-interval <N> Repeat every N periods (default 1; 2 = every other week)
          --recur-days <days>  Weekdays for weekly/monthly/yearly, comma-separated
                               (e.g. fri or mon,wed,fri). Not valid with --recur daily.
                               Defaults to the due date's weekday.
          --recur-until <date> Repeat until this date (ISO 8601). Omit both this and
                               --recur-count to repeat forever.
          --recur-count <N>    Stop after N occurrences. Mutually exclusive with
                               --recur-until.
          --clear-recur        (update only) make the reminder non-repeating
          Same flag names and semantics as `apple-calendar create`.

        LOCATION OPTIONS (create/update) — alert on arriving at / leaving a place:
          --lat <deg>          Latitude, WGS-84 decimal degrees. Requires --lng.
          --lng <deg>          Longitude, WGS-84 decimal degrees. Requires --lat.
          --location-name <t>  Label for the place (default: "lat,lng")
          --radius <meters>    Geofence radius; omit to use the system default
          --proximity <p>      enter (default) = alert on arrival
                               leave          = alert on departure
          Needs Location Services access; a denial is reported as an error rather
          than saving a reminder whose alarm would never fire. Works with or
          without --due (combine to get both a time and a place trigger).
          Tip: get coordinates with `apple-location forward --address "..."`.
          Note: pass WGS-84 here (apple-location's `latitude`/`longitude`), NOT
          the gcj02_* variant.

        UPDATE OPTIONS:
          --id <reminder_id>   Reminder ID (required, from list output)
          --title <title>      New title
          --due <datetime>     New due date
          --list <name>        Move to a different list
          --priority <0-9>     New priority
          --notes <text>       New notes
          --clear-recur        Make the reminder non-repeating
                               (recurrence flags above add or replace the rule)
          --clear-location     Remove the geofence alarm from this reminder
                               (location flags above add or replace it)

        COMPLETE OPTIONS:
          --id <reminder_id>   Reminder ID (required, from list output)
          --undo               Mark as incomplete instead

        DELETE OPTIONS:
          --id <reminder_id>   Reminder ID (required, from list output)

        EXAMPLES:
          apple-reminders list
          apple-reminders list --incomplete --limit 10
          apple-reminders list --list "Shopping"
          apple-reminders create --title "Buy groceries" --due 2026-02-25T18:00
          # Remind me when I ARRIVE at Shenzhen North station (200m geofence):
          apple-reminders create --title "Pick up parcel" --location-name "Shenzhen North" \\
              --lat 22.6099 --lng 114.0289 --radius 200 --proximity enter
          # Remind me when I LEAVE the office:
          apple-reminders create --title "Buy milk" --location-name "Office" \\
              --lat 22.5431 --lng 114.0579 --proximity leave
          # Every Monday at 09:00, forever — one repeating reminder, not many copies:
          apple-reminders create --title "Weekly report" --due 2026-08-03T09:00 \\
              --recur weekly --recur-days mon
          # Every other day, 10 times:
          apple-reminders create --title "Water plants" --due 2026-08-03T08:00 \\
              --recur daily --recur-interval 2 --recur-count 10
          apple-reminders update --id <reminder_id> --clear-recur
          apple-reminders update --id <reminder_id> --clear-location
          apple-reminders update --id <reminder_id> --title "New title" --due 2026-03-01T10:00
          apple-reminders complete --id <reminder_id>
          apple-reminders complete --id <reminder_id> --undo
          apple-reminders delete --id <reminder_id>

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        guard let subcommand = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Use --help for usage.")
        }
        let shared = NativeToolCall(tool: CalendarTool.name, argv: call.argv,
                                    stdin: call.stdin, stdout: call.stdout, stderr: call.stderr)
        switch subcommand {
        case "list": return CalendarTool.reminders(shared)
        case "create": return CalendarTool.remind(shared)
        case "update": return CalendarTool.updateReminder(shared)
        case "complete": return CalendarTool.completeReminder(shared)
        case "delete": return CalendarTool.deleteReminder(shared)
        default:
            _ = call.help(help)
            return call.usage(subcommand, "Unknown command '\(subcommand)'. Valid commands: list, create, update, complete, delete. Use --help for details.")
        }
    }
}
