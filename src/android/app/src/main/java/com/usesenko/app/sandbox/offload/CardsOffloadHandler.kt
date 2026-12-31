package com.usesenko.app.sandbox.offload

import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult

/**
 * `senko-cards`: the JSON shape, limits and an example of each card the agent writes itself. The system prompt names
 * every card and says when to use it; the shapes live here so they are read only when a card is about to be written.
 * iOS twin: NativeOffloads/CardsTool.swift.
 */
class CardsOffloadHandler : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val arguments = request.argv.drop(1)
        val asked = arguments.filterNot { it.startsWith("-") }
        if (asked.isEmpty() || arguments.any { it == "--help" || it == "-h" }) return NativeOffloadResult(0, CardReference.help)
        val text = CardReference.textFor(asked)
            ?: return NativeOffloadResult(
                2,
                "senko-cards: no card named ${CardReference.unknown(asked).joinToString(", ")}. " +
                    "Cards: ${CardReference.names.joinToString(", ")}.\n",
            )
        return NativeOffloadResult(0, text + "\n")
    }
}

/**
 * What `senko-cards` prints. The examples are the files in src/shared/blocks/prompt_examples, character for character
 * (PromptExampleBlocksTest).
 */
internal object CardReference {
    /** [when]: when to write the card, as the prompt's own list says it. */
    data class Card(val name: String, val `when`: String, val example: String, val rules: String)

    val names: List<String> get() = cards.map { it.name }

    val help: String
        get() = """
senko-cards - The JSON shape of each card you can write in a reply

USAGE:
  senko-cards <name>...    Shape, limits and an example of those cards
  senko-cards all          Every card

A card is a fenced block: the opening fence with the card's name on its own line, one JSON
object on the next line, and the closing fence alone on the line after it. One card per
fence; never put a card on a single line or inside inline code.

CARDS:
""".trimStart() + cards.joinToString("\n") { "  ${it.name.padEnd(10)} ${it.`when`}" } + "\n"

    /** The names in [asked] that are not cards. */
    fun unknown(asked: List<String>): List<String> = asked.filter { name -> name != "all" && cards.none { it.name == name } }

    /** The reference for [asked] (`all` for every card), or null when one of them is not a card. */
    fun textFor(asked: List<String>): String? {
        if ("all" in asked) return cards.joinToString("\n\n", transform = ::entry)
        if (unknown(asked).isNotEmpty()) return null
        return asked.mapNotNull { name -> cards.firstOrNull { it.name == name } }.joinToString("\n\n", transform = ::entry)
    }

    private fun entry(card: Card): String =
        "${card.name}: ${card.`when`}.\n```${card.name}\n${card.example}\n```\n${card.rules}"

    val cards: List<Card> = listOf(
        Card(
            name = "choices", `when` = "the user must pick between concrete options",
            example = """{"prompt":"Which flight should I book?","options":[{"label":"8:05 AM · 120 EUR","send":"Book the 8:05 flight"},{"label":"1:30 PM · 95 EUR"}],"multi":false}""",
            rules = "At most 6 options, labels at most 40 characters. `send` is the text sent when the option is tapped (the label when left out). `multi` true lets the user pick several.",
        ),
        Card(
            name = "chart", `when` = "numeric series worth seeing as a line, bar, area or point chart",
            example = """{"title":"Daily steps","kind":"bar","x":{"type":"time","label":"Day"},"y":{"label":"Steps","unit":"steps"},"series":[{"name":"Steps","points":[["2026-09-25",8012],["2026-09-26",10450]]}]}""",
            rules = "`kind` is line, bar, area or point. `x.type` is time, category or number; time values are ISO 8601 such as `2026-09-25` or `2026-09-25T08:00:00Z`, uppercase T and Z. At most 4 series and 500 points in total, so aggregate first.",
        ),
        Card(
            name = "checklist", `when` = "a list the user will tick off",
            example = """{"title":"Packing","items":[{"title":"Charger","done":true},{"title":"Passport","done":false}]}""",
            rules = "Ticks are kept on the device.",
        ),
        Card(
            name = "track", `when` = "a parcel or flight you looked up",
            example = """{"kind":"parcel","carrier":"DHL","id":"JD014600006281230704","status":"in_transit","eta":"2026-10-03","events":[{"time":"2026-09-30T22:10:00+02:00","text":"Departed facility"}],"source_url":"https://www.dhl.com/track","checked_at":"2026-10-01T09:12:00-06:00"}""",
            rules = "`kind` is parcel or flight. `status` is one of scheduled, in_transit, out_for_delivery, delivered, departed, landed, delayed, cancelled, exception, unknown. `checked_at` is required and, like every event `time`, must be a full ISO 8601 instant with seconds and a UTC offset (e.g. `2026-10-01T09:12:00-06:00`); `eta` may also be a date `YYYY-MM-DD`; `source_url` is a plain https URL. `checked_at` = the time you performed the lookup (now); `source_url` = the page you actually read.",
        ),
        Card(
            name = "countdown", `when` = "a moment the user is waiting for, or a timer",
            example = """{"title":"Flight to Lisbon","target":"2026-10-24T07:45:00-06:00","kind":"event","note":"Gate closes 07:15"}""",
            rules = "`kind` is event or timer. `target` is a full ISO 8601 instant with seconds and a UTC offset, or a date `YYYY-MM-DD` meaning local midnight; for a timer set `target` = now + the duration. `note` is optional.",
        ),
        Card(
            name = "contact", `when` = "one person or place you looked up",
            example = """{"kind":"place","name":"Cafe Tacuba","subtitle":"Mexican restaurant","phone":"+52 55 5521 2048","address":"Tacuba 28, Centro, Mexico City","hours":"Open today 08:00-23:30","url":"https://cafetacuba.com.mx"}""",
            rules = "`kind` is person or place. Optional phone, email, address, hours, url and numeric lat/lon; only include details you actually found.",
        ),
        Card(
            name = "table", `when` = "a few options compared side by side",
            example = """{"title":"Phones compared","columns":["Model","Price","Battery"],"rows":[["Pixel 10","799 USD","24 h"],["iPhone 17","829 USD","22 h"]],"highlight":0}""",
            rules = "At most 8 columns and 50 rows; cells are short strings. `highlight` is the 0-based index of the recommended row (optional).",
        ),
        Card(
            name = "recipe", `when` = "a recipe, or a how-to with things to gather and steps to follow",
            example = """{"title":"Weeknight chili","servings":"4 servings","time":"45 min","ingredients":["500 g ground beef","1 onion, diced"],"steps":["Brown the beef with the onion.","Add the beans and simmer 30 minutes."]}""",
            rules = "At most 40 ingredients and 30 steps; ticks are kept on the device. Optional `source_url`.",
        ),
        Card(
            name = "clock", `when` = "the user asks what time it is here or somewhere else",
            example = """{"title":"World clock","places":[{"label":"Here"},{"label":"Tokyo","tz":"Asia/Tokyo"},{"tz":"America/New_York"}]}""",
            rules = "1-6 places. Omit `tz` for the device's own time, otherwise an IANA zone such as `Asia/Tokyo`. The card shows the live time, so never write times yourself.",
        ),
        Card(
            name = "artifact", `when` = "a file or app you created that the user should open",
            example = """{"title":"Trip planner","description":"Interactive itinerary with map and budget","path":"/var/senko/workspace/trip/index.html"}""",
            rules = "For a web app, report, image or document. `path` is the absolute file path under /var/senko/workspace, /var/senko/attachments, /var/senko/shared or /var/senko/mounts, or use `url` (http/https, e.g. a local server you started or a published app) instead. The card opens it in the in-app preview.",
        ),
        Card(
            name = "receipt", `when` = "a bill, receipt or shared cost",
            example = """{"title":"Dinner","currency":"USD","items":[{"name":"Pasta","qty":2,"price":14.5},{"name":"Wine","price":32}],"tax_percent":8.25,"tip_percent":18,"split":2}""",
            rules = "List each item with its unit `price` (and `qty` when more than 1; a negative price is a discount). Never add up totals yourself: the card computes subtotal, tax, tip, total and each person's share, and lets the user change the tip and people. Optional `currency` ISO code, `tax_percent`, `tax_included` true when prices already include tax, `tip_percent` 0-100, `split` 1-20 people.",
        ),
        Card(
            name = "checkout", `when` = "the cart is ready at a shop's checkout and the user pays",
            example = """{"url":"https://shop.example.com/checkout","title":"Coffee order","items":[{"name":"Espresso beans 12 oz","qty":2,"price":22}],"total":51.5,"currency":"USD","note":"Includes $7.50 shipping"}""",
            rules = "url is the https page where the user pays (required). total is the number the page shows; leave it out when there is no final total yet. Up to 10 items. note up to 120 characters.",
        ),
        Card(
            name = "score", `when` = "a game you looked up",
            example = """{"sport":"soccer","league":"Liga MX","status":"live","clock":"67'","home":{"name":"Club America","abbr":"AME","score":2},"away":{"name":"Chivas","abbr":"CHI","score":1},"checked_at":"2026-10-11T20:07:00-06:00"}""",
            rules = "`sport` is soccer, baseball, basketball, football (the NFL), hockey (the NHL) or rugby. `status` is scheduled, live, halftime, final, postponed or cancelled. `clock` is the game clock or phase such as `Q3 4:21` or `Top 7th`. Optional `start` and `venue`, `periods` as objects with `label`, `home` and `away` scores, `events` as objects with `time`, `team` (home or away) and `text`, and `source_url`. `checked_at` = the time you performed the lookup, a full ISO 8601 instant with seconds and a UTC offset. Only include scores you actually found.",
        ),
        Card(
            name = "stock", `when` = "a price you looked up (stock, crypto, index, fund or currency pair)",
            example = """{"kind":"stock","symbol":"AAPL","name":"Apple Inc.","currency":"USD","price":227.52,"change":-1.84,"change_percent":-0.8,"market":"open","range":"1D","points":[["2026-10-12T09:30:00-04:00",229.36],["2026-10-12T12:00:00-04:00",227.52]],"checked_at":"2026-10-12T12:00:00-04:00"}""",
            rules = "`kind` is stock, crypto, index, fund or fx. `market` is open, closed, pre or post. `price` is a number; `change` and `change_percent` are numbers versus the previous close. `points` are [instant, price] pairs for the sparkline over `range` (1D, 5D, 1M, 1Y). Optional `stats` as objects with `label` and `value` strings (Open, High, Low, Volume) and `source_url`. `checked_at` = the time you performed the lookup, a full ISO 8601 instant with seconds and a UTC offset. Only include figures you actually found.",
        ),
        Card(
            name = "trip", `when` = "an itinerary or trip plan",
            example = """{"title":"Lisbon weekend","days":[{"date":"2026-10-24","label":"Arrival","items":[{"kind":"flight","time":"07:45","end":"23:10","title":"MEX to LIS, AM 1"},{"kind":"hotel","title":"Memmo Alfama","address":"Travessa das Merceeiras 27, Lisboa"}]}]}""",
            rules = "`days` each have a `date` (YYYY-MM-DD), an optional `label` and `items`. An item's `kind` is flight, train, bus, car, hotel, food, activity, event or note, with optional local `time` and `end` as HH:MM 24-hour, `detail`, `address` and `url`. At most 14 days and 15 items per day.",
        ),
    )
}
