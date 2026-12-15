package com.usesenko.app.sandbox.offload

internal const val PHOTOS_HELP =
    "android-photos - query and manage the photos and videos on this device.\n" +
    "\n" +
    "Usage:\n" +
    "  android-photos <subcommand> [options]\n" +
    "\n" +
    "Subcommands:\n" +
    "  list [--type photo|video|all] [--start <date> --end <date> | --days <n>] [--limit <n>]\n" +
    "        List media. --start and --end are ISO dates; --days <n> is the\n" +
    "        last n days up to now. --limit: default 20, at most 100.\n" +
    "  stats\n" +
    "        Totals for the photo library.\n" +
    "  near --lat <latitude> --lon <longitude> [--radius <km>] [--limit <n>]\n" +
    "        Photos taken around a point. --radius is in kilometres (default 1).\n" +
    "        --limit: default 20, at most 100. Only the newest 500 photos are scanned.\n" +
    "        Prints a JSON array, or one plain sentence when nothing matches.\n" +
    "  albums [--type user|smart|all]\n" +
    "        List albums.\n" +
    "  album (--id <bucket id> | --name <name>) [--limit <n>]\n" +
    "        List what one album holds. --name matches any album whose name contains\n" +
    "        the text. --limit: default 50, at most 200.\n" +
    "  export --id <asset id> [--size thumb|medium|original]\n" +
    "        Copy one item out as a file. --size defaults to original. A video can only\n" +
    "        be exported as original; thumb and medium fail with the error not_supported.\n" +
    "  import <file> [--album-name <name>]\n" +
    "        Add a file to the library. --path <file> can replace the operand.\n" +
    "        save is an alias of import.\n" +
    "  create-album --name <name>\n" +
    "        Creates nothing on Android; see the notes.\n" +
    "  favorite --id <asset id>\n" +
    "        Toggle the favorite flag; favorite in the output is the new state.\n" +
    "        Needs Android 11 or later.\n" +
    "  delete --ids <id,id,...> --confirm\n" +
    "        Delete the items in a comma separated list of ids.\n" +
    "\n" +
    "Options:\n" +
    "  --compact     Print the JSON on one line\n" +
    "  -q, --quiet   For an error, print only its error code\n" +
    "  -h, --help    Show this help (after a subcommand)\n" +
    "  Options can also be written --name=value.\n" +
    "\n" +
    "Older aliases: --max for --limit, --lng for --lon, and near <latitude> <longitude>\n" +
    "with two positional operands. Prefer the flag form.\n" +
    "\n" +
    "Notes:\n" +
    "  - There are no smart albums. albums --type smart returns an empty list with a note,\n" +
    "    and user and all give the same list.\n" +
    "  - An empty album cannot be created. create-album returns a note that points to\n" +
    "    import --album-name, which makes the album by putting a file in it.\n" +
    "  - On Android 11 or later, changing or deleting media that another app owns fails\n" +
    "    with the error write_denied: this command cannot show the system's consent dialog.\n" +
    "  - export writes into the calling chat's offloads folder and returns linux_path\n" +
    "    (/var/senko/offloads/...), senko_url (senko://offloads/...) and host_path.\n" +
    "    Outside a chat it returns only host_path, with a note that the sandbox cannot\n" +
    "    reach that file.\n" +
    "\n" +
    "Errors:\n" +
    "  Printed as JSON: {\"error\": \"...\", \"message\": \"...\"}\n"
