package com.usesenko.app.sandbox.offload

internal const val LOCATION_HELP =
    "android-location - the device's current location, and reverse and forward geocoding.\n" +
    "\n" +
    "Usage:\n" +
    "  android-location [current] [--timeout <seconds>]\n" +
    "  android-location geocode --lat <latitude> --lon <longitude>\n" +
    "  android-location forward --address <text>\n" +
    "\n" +
    "Subcommands:\n" +
    "  current   The last known or a fresh fix, plus its address. This is the default.\n" +
    "            --timeout sets how many seconds to wait for a fix (default 8).\n" +
    "  geocode   Turn coordinates into an address.\n" +
    "  forward   Turn an address into coordinates.\n" +
    "\n" +
    "Options:\n" +
    "  --compact     Print the JSON on one line\n" +
    "  -q, --quiet   For an error, print only its error code\n" +
    "  -h, --help    Show this help\n" +
    "  Options can also be written --name=value.\n" +
    "\n" +
    "Output:\n" +
    "  current and forward print a JSON object.\n" +
    "  geocode prints plain text, not JSON: the address, one line per address line, or\n" +
    "  the sentence \"No address found for (<latitude>, <longitude>).\"\n" +
    "\n" +
    "Older forms still accepted:\n" +
    "  android-location geocode <latitude> <longitude>   two positional operands\n" +
    "  --lng                                             alias of --lon\n" +
    "\n" +
    "Notes:\n" +
    "  Needs the ACCESS_FINE_LOCATION or ACCESS_COARSE_LOCATION permission.\n" +
    "  Geocoding needs a geocoder backend on the device (Google Play services or the\n" +
    "  device maker's equivalent).\n" +
    "\n" +
    "Errors:\n" +
    "  Printed as JSON: {\"error\": \"...\", \"message\": \"...\", \"enabled_providers\": [...]}\n"
