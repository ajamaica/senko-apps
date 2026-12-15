package com.usesenko.app.sandbox.offload

internal const val WEATHER_HELP =
    "android-weather - current conditions, hourly and daily forecast, alerts and a combined\n" +
    "report. The data comes from Open-Meteo; no API key is needed.\n" +
    "\n" +
    "Usage:\n" +
    "  android-weather current [--lat <latitude> --lon <longitude>]\n" +
    "  android-weather hourly  [--hours <n>] [--lat <latitude> --lon <longitude>]\n" +
    "  android-weather daily   [--days <n>] [--lat <latitude> --lon <longitude>]\n" +
    "  android-weather alerts  [--lat <latitude> --lon <longitude>]\n" +
    "  android-weather report  [--hours <n>] [--days <n>] [--block] [--label <name>]\n" +
    "                          [--lat <latitude> --lon <longitude>]\n" +
    "  android-weather <lat> <lon>\n" +
    "\n" +
    "Options:\n" +
    "  --lat, --lon    The place to report on. Without them the device's location is used,\n" +
    "                  which needs the location permission.\n" +
    "  --hours <n>     Hours of hourly forecast (default 24, at most 48).\n" +
    "  --days <n>      Days of daily forecast (default 7, at most 10).\n" +
    "  --block         For report only. Adds weather_block: a fenced ```weather block.\n" +
    "                  Paste it unchanged into the reply to show a weather card.\n" +
    "  --label <name>  The place name on the card (default: the city found by reverse\n" +
    "                  geocoding).\n" +
    "  --compact       Print the JSON on one line\n" +
    "  -q, --quiet     For an error, print only its error code\n" +
    "  -h, --help      Show this help\n" +
    "  Options can also be written --name=value.\n" +
    "\n" +
    "Older form: the two positional operands <lat> <lon> give a combined report as plain\n" +
    "text, not JSON. --lng is an alias of --lon.\n" +
    "\n" +
    "Notes:\n" +
    "  - Coordinates are decimal degrees: latitude from -90 to 90, longitude from -180 to 180.\n" +
    "  - alerts always returns an empty list, because Open-Meteo has no government alerts.\n" +
    "    Its note points to regional services.\n" +
    "  - On mobile networks in mainland China the service may time out. The error then\n" +
    "    carries a hint.\n" +
    "\n" +
    "Errors:\n" +
    "  Printed as JSON:\n" +
    "  {\"error\": \"weather_fetch_failed\", \"message\": \"...\", \"endpoint\": \"...\"}\n"
