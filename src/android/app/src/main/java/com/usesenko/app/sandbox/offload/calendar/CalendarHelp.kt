package com.usesenko.app.sandbox.offload

internal const val CALENDAR_HELP =
    "android-calendar - list, create, update and delete calendar events, and query free/busy.\n" +
    "\n" +
    "Usage:\n" +
    "  android-calendar [list] [--today | --days <n> | --start <date> --end <date>]\n" +
    "                   [--limit <n>] [--calendar <name>] [--block]\n" +
    "  android-calendar create --title <text> --start <date> [--end <date>] [--notes <text>]\n" +
    "                   [--location <text>] [--all-day] [--alarm <minutes>]\n" +
    "                   [--calendar <name> | --calendar-id <id>] [--dry-run [--block]]\n" +
    "  android-calendar update --id <event id> [--title <text>] [--start <date>]\n" +
    "                   [--end <date>] [--notes <text>] [--location <text>]\n" +
    "                   [--alarm <minutes>] [--calendar <name> | --calendar-id <id>]\n" +
    "  android-calendar delete --id <event id>\n" +
    "  android-calendar freebusy --start <date> --end <date>\n" +
    "  android-calendar calendars\n" +
    "\n" +
    "Subcommands:\n" +
    "  list        Events in a range. This is the default when no subcommand is given.\n" +
    "              --today is today; --days <n> is the last n days up to now; with no\n" +
    "              range flag the range is the last 24 hours. For upcoming events give\n" +
    "              --start and --end. --limit caps the count (default 50).\n" +
    "              --calendar keeps one calendar, chosen by name.\n" +
    "  create      Add an event. --title and --start are required. A timed event\n" +
    "              without --end lasts one hour.\n" +
    "  update      Change the event --id names. Takes the same fields as create,\n" +
    "              except --all-day and --dry-run.\n" +
    "  delete      Remove the event --id names.\n" +
    "  freebusy    Busy and free time between --start and --end.\n" +
    "  calendars   List the writable calendars.\n" +
    "\n" +
    "Options:\n" +
    "  --block       Adds agenda_block to the output: a fenced ```agenda card. Paste it\n" +
    "                unchanged into the reply.\n" +
    "  --dry-run     Checks the arguments exactly as create does and resolves the\n" +
    "                calendar, but saves nothing. With --block it returns a draft card\n" +
    "                the user can add. With --notes or --alarm the card is left out and\n" +
    "                a _warning comes back in its place.\n" +
    "  --all-day     --start and --end are then the first and the last day of the event.\n" +
    "  --alarm       Reminder, in minutes before the start.\n" +
    "  --compact     Print the JSON on one line\n" +
    "  -q, --quiet   For an error, print only its error code\n" +
    "  -h, --help    Show this help\n" +
    "  Options can also be written --name=value. A relative offset that starts with -\n" +
    "  must be written that way: --start=-7d, not --start -7d. A plain negative number\n" +
    "  is accepted either way.\n" +
    "\n" +
    "Dates:\n" +
    "  ISO 8601 date and time, for example 2026-03-14T09:30 or 2026-03-14T09:30:00+01:00.\n" +
    "  Seconds are optional. A zone (Z or an offset) is honoured only when the seconds\n" +
    "  are written; otherwise the time is local.\n" +
    "  A bare YYYY-MM-DD means midnight, local time.\n" +
    "  Relative shorthand counts from now: -7d, -2h, +30m.\n" +
    "\n" +
    "Examples:\n" +
    "  android-calendar list --today --block\n" +
    "  android-calendar list --start=+0m --end=+7d\n" +
    "  android-calendar list --start=-7d --end=+0m\n" +
    "  android-calendar create --title \"Lunch\" --start 2026-03-14T12:30 --dry-run --block\n" +
    "\n" +
    "Older aliases: --max for --limit, --description for --notes.\n" +
    "\n" +
    "Errors:\n" +
    "  Printed as JSON: {\"error\": \"...\", \"message\": \"...\"}\n"
