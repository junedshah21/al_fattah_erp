"""Global reference data generator (run with a Python environment that has the pinned packages below).

    pip install pycountry==26.2.16 babel==2.19.0 phonenumbers==9.0.45 geonamescache==3.0.2
    python tools/afgen/refdata.py

Sources and licences (see docs/phase01/REFERENCE_DATA_SOURCES.md):
  * Countries, subdivisions, currency codes: ISO 3166-1/3166-2/4217 via pycountry (Debian iso-codes data, LGPL-2.1).
  * Currency names/symbols/minor units, language names, text direction, territory currencies:
    Unicode CLDR via Babel (Unicode License v3; Babel BSD-3-Clause).
  * International dialing codes: libphonenumber metadata via phonenumbers (Apache-2.0).
  * Cities (population >= 500,000 or national capital), coordinates, postal-code patterns:
    GeoNames via geonamescache (data CC BY 4.0 - attribution "GeoNames, geonames.org"; package MIT).
  * Time zones: IANA tz database (public domain) zone.tab from the system tzdata.
Indian-specific defaults are deliberately absent: no default country, currency, tax or financial year is assumed."""
import datetime
import os
import sys
from zoneinfo import ZoneInfo

import babel
import babel.core
import geonamescache
import phonenumbers
import pycountry
from babel import Locale
from babel.numbers import get_currency_name, get_currency_precision, get_currency_symbol, get_territory_currencies

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from seedgen import Raw, SeedFile, ins  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

# Address practice: countries where a state/province is normally part of a postal address.
REQUIRES_SUBDIVISION = {"US", "CA", "AU", "BR", "MX", "IN", "CN", "MY", "AR", "JP", "IT", "ES", "AE", "NG", "VE", "ID"}
US_CUSTOMARY = {"US", "LR", "MM"}

LANGUAGES = ["en", "ar", "fr", "es", "pt", "de", "it", "nl", "tr", "ru", "uk", "pl", "ro", "cs", "hu", "el", "sv", "da", "fi", "nb",
             "he", "fa", "ur", "hi", "bn", "pa", "ta", "te", "mr", "gu", "ml", "kn", "zh", "ja", "ko", "th", "vi", "id", "ms",
             "fil", "sw", "am", "ha", "yo", "ig", "zu", "af", "az", "kk", "uz", "ps", "ku", "sq", "sr", "hr", "bg", "sk", "sl",
             "lt", "lv", "et", "ka", "hy", "ne", "si", "km", "lo", "my", "mn"]
UI_LANGUAGES = {"en"}   # translated UI available in Phase 01 (others are RTL/LTR-ready for future translation)

UNITS = [
    # code, name, category, symbol, system, base, factor, offset
    ("EA", "Each", "COUNT", "ea", "OTHER", "EA", 1, 0), ("PR", "Pair", "COUNT", "pr", "OTHER", "EA", 2, 0),
    ("DZ", "Dozen", "COUNT", "dz", "OTHER", "EA", 12, 0), ("BOX", "Box", "COUNT", "box", "OTHER", "BOX", 1, 0),
    ("PK", "Pack", "COUNT", "pk", "OTHER", "PK", 1, 0), ("SET", "Set", "COUNT", "set", "OTHER", "SET", 1, 0),
    ("M", "Metre", "LENGTH", "m", "METRIC", "M", 1, 0), ("MM", "Millimetre", "LENGTH", "mm", "METRIC", "M", 0.001, 0),
    ("CM", "Centimetre", "LENGTH", "cm", "METRIC", "M", 0.01, 0), ("KM", "Kilometre", "LENGTH", "km", "METRIC", "M", 1000, 0),
    ("IN", "Inch", "LENGTH", "in", "IMPERIAL", "M", 0.0254, 0), ("FT", "Foot", "LENGTH", "ft", "IMPERIAL", "M", 0.3048, 0),
    ("YD", "Yard", "LENGTH", "yd", "IMPERIAL", "M", 0.9144, 0), ("MI", "Mile", "LENGTH", "mi", "IMPERIAL", "M", 1609.344, 0),
    ("KG", "Kilogram", "MASS", "kg", "METRIC", "KG", 1, 0), ("G", "Gram", "MASS", "g", "METRIC", "KG", 0.001, 0),
    ("MG", "Milligram", "MASS", "mg", "METRIC", "KG", 0.000001, 0), ("T", "Tonne", "MASS", "t", "METRIC", "KG", 1000, 0),
    ("LB", "Pound", "MASS", "lb", "IMPERIAL", "KG", 0.45359237, 0), ("OZ", "Ounce", "MASS", "oz", "IMPERIAL", "KG", 0.028349523125, 0),
    ("L", "Litre", "VOLUME", "L", "METRIC", "L", 1, 0), ("ML", "Millilitre", "VOLUME", "mL", "METRIC", "L", 0.001, 0),
    ("M3", "Cubic metre", "VOLUME", "m³", "METRIC", "L", 1000, 0), ("GAL_US", "US gallon", "VOLUME", "gal", "US", "L", 3.785411784, 0),
    ("GAL_UK", "Imperial gallon", "VOLUME", "gal", "IMPERIAL", "L", 4.54609, 0),
    ("M2", "Square metre", "AREA", "m²", "METRIC", "M2", 1, 0), ("HA", "Hectare", "AREA", "ha", "METRIC", "M2", 10000, 0),
    ("SQFT", "Square foot", "AREA", "ft²", "IMPERIAL", "M2", 0.09290304, 0), ("ACRE", "Acre", "AREA", "ac", "IMPERIAL", "M2", 4046.8564224, 0),
    ("S", "Second", "TIME", "s", "METRIC", "S", 1, 0), ("MIN", "Minute", "TIME", "min", "OTHER", "S", 60, 0),
    ("H", "Hour", "TIME", "h", "OTHER", "S", 3600, 0), ("DAY", "Day", "TIME", "d", "OTHER", "S", 86400, 0),
    ("C", "Degree Celsius", "TEMPERATURE", "°C", "METRIC", "C", 1, 0),
    ("F", "Degree Fahrenheit", "TEMPERATURE", "°F", "US", "C", 0.5555555555555556, -17.77777777777778),
    ("K", "Kelvin", "TEMPERATURE", "K", "METRIC", "C", 1, -273.15),
    ("J", "Joule", "ENERGY", "J", "METRIC", "J", 1, 0), ("KWH", "Kilowatt-hour", "ENERGY", "kWh", "METRIC", "J", 3600000, 0),
    ("B", "Byte", "DATA", "B", "OTHER", "B", 1, 0), ("KB", "Kilobyte", "DATA", "kB", "OTHER", "B", 1000, 0),
    ("MB", "Megabyte", "DATA", "MB", "OTHER", "B", 1000000, 0), ("GB", "Gigabyte", "DATA", "GB", "OTHER", "B", 1000000000, 0),
]

# Well-known disposable / temporary mailbox services (domain names are facts; list curated by the project
# and maintainable in Platform Admin > Registration Abuse). Not exhaustive by design.
DISPOSABLE = """mailinator.com guerrillamail.com guerrillamail.net guerrillamail.org guerrillamailblock.com sharklasers.com grr.la
10minutemail.com 10minutemail.net temp-mail.org tempmail.com tempmailo.com tempail.com yopmail.com yopmail.net yopmail.fr
trashmail.com trashmail.de trashmail.net getnada.com nada.email dispostable.com maildrop.cc throwawaymail.com fakeinbox.com
mintemail.com mohmal.com emailondeck.com mailnesia.com mailcatch.com spamgourmet.com spambox.us mytemp.email tempr.email
discard.email discardmail.com moakt.com burnermail.io getairmail.com inboxkitten.com mail.tm emailfake.com fakemail.net
spam4.me tmail.ws tmpmail.org tmpmail.net mailpoof.com 33mail.com anonbox.net jetable.org mailtemp.info emltmp.com
byom.de wegwerfmail.de einrot.com trbvm.com mvrht.com""".split()


def utc_offset(tz):
    off = datetime.datetime(2026, 1, 15, 12, tzinfo=ZoneInfo(tz)).utcoffset()
    mins = int(off.total_seconds() // 60)
    sign = "+" if mins >= 0 else "-"
    mins = abs(mins)
    return f"{sign}{mins // 60:02d}:{mins % 60:02d}"


def main():
    currencies = {}
    for c in pycountry.currencies:
        try:
            name = get_currency_name(c.alpha_3, locale="en")
            sym = get_currency_symbol(c.alpha_3, locale="en")
            prec = get_currency_precision(c.alpha_3)
        except Exception:
            name, sym, prec = c.name, c.alpha_3, 2
        if c.alpha_3 in ("XXX", "XTS"):   # "no currency" / testing codes
            continue
        currencies[c.alpha_3] = (getattr(c, "numeric", None), name, sym if len(sym) <= 10 else c.alpha_3, prec)

    gc = geonamescache.GeonamesCache()
    gn_countries = {v["iso"]: v for v in gc.get_countries().values()}

    f = SeedFile("SEED_REFERENCE_DATA", "Global reference data: currencies, countries, subdivisions, languages, time zones, cities, units, disposable domains")
    for code, (num, name, sym, prec) in sorted(currencies.items()):
        f.add(ins("cfg_currencies", {"currency_code": code, "numeric_code": num, "currency_name": name, "symbol": sym,
                                     "minor_units": prec, "status": "ACTIVE"}))
    f.flush()
    for c in sorted(pycountry.countries, key=lambda x: x.alpha_2):
        cc = c.alpha_2
        ref = datetime.date(2026, 1, 1)
        try:
            cur = [x for x in get_territory_currencies(cc, start_date=ref, end_date=ref, tender=True) if x in currencies]
        except KeyError:   # territory unknown to CLDR (e.g. uninhabited)
            cur = []
        dial = phonenumbers.country_code_for_region(cc)
        gn = gn_countries.get(cc, {})
        f.add(ins("cfg_countries", {"country_code": cc, "iso3_code": c.alpha_3, "numeric_code": c.numeric, "country_name": getattr(c, "common_name", None) or c.name,
                                    "official_name": getattr(c, "official_name", None), "dialing_code": f"+{dial}" if dial else None,
                                    "default_currency": cur[0] if cur else None,
                                    "requires_subdivision": "Y" if cc in REQUIRES_SUBDIVISION else "N",
                                    "postal_code_regex": None if cc == "AE" else (gn.get("postalcoderegex") or None),  # Abu Dhabi Onwani / other emirates: no single national regex
                                    "measurement_system": "US" if cc in US_CUSTOMARY else "METRIC", "status": "ACTIVE"}))
    f.flush()
    for s in sorted(pycountry.subdivisions, key=lambda x: x.code):
        f.add(ins("cfg_subdivisions", {"tenant_id": None, "country_code": s.country_code, "subdivision_code": s.code,
                                       "subdivision_name": s.name, "subdivision_type": s.type, "status": "ACTIVE"}))
    f.flush()
    likely = babel.core.get_global("likely_subtags")
    for lang in LANGUAGES:
        loc = Locale.parse(lang)
        full = likely.get(lang, lang)
        parts = full.split("_")
        locale_code = parts[0] + ("-" + parts[-1] if len(parts) > 1 and len(parts[-1]) == 2 else "")
        f.add(ins("cfg_languages", {"language_code": lang, "locale_code": locale_code, "language_name": loc.get_display_name("en"),
                                    "native_name": loc.get_display_name(lang),
                                    "text_direction": "RTL" if loc.character_order == "right-to-left" else "LTR",
                                    "ui_available": "Y" if lang in UI_LANGUAGES else "N", "status": "ACTIVE"}))
    f.flush()
    seen_primary = set()
    tzrows = []
    with open("/usr/share/zoneinfo/zone.tab") as fh:
        for line in fh:
            if line.startswith("#") or not line.strip():
                continue
            cc, _, tz = line.split("\t")[:3]
            tz = tz.strip()
            prim = "N" if cc in seen_primary else "Y"   # zone.tab lists the most populous zone of a country first
            seen_primary.add(cc)
            tzrows.append((tz, cc, prim))
    tzrows.append(("UTC", None, "N"))
    known_cc = {c.alpha_2 for c in pycountry.countries}
    for tz, cc, prim in sorted(tzrows):
        f.add(ins("cfg_time_zones", {"tz_name": tz, "country_code": cc if cc in known_cc else None, "utc_offset": utc_offset(tz),
                                     "is_primary": prim, "status": "ACTIVE"}))
    f.flush()
    capitals = {v["iso"]: v.get("capital") for v in gc.get_countries().values()}
    n = 0
    for city in sorted(gc.get_cities().values(), key=lambda x: (x["countrycode"], x["name"])):
        if city["countrycode"] not in known_cc:
            continue
        if city["population"] >= 500000 or city["name"] == capitals.get(city["countrycode"]):
            n += 1
            f.add(ins("cfg_cities", {"tenant_id": None, "country_code": city["countrycode"], "city_name": city["name"][:200],
                                     "latitude": round(city["latitude"], 6), "longitude": round(city["longitude"], 6),
                                     "geonames_id": city["geonameid"], "status": "ACTIVE"}))
    f.flush()
    for code, name, cat, sym, system, base, factor, offset in UNITS:
        f.add(ins("cfg_units", {"tenant_id": None, "unit_code": code, "unit_name": name, "category": cat, "symbol": sym,
                                "unit_system": system, "base_unit_code": base, "conversion_factor": factor,
                                "conversion_offset": offset, "status": "ACTIVE"}))
    f.flush()
    for d in sorted(set(DISPOSABLE)):
        f.add(ins("saas_disposable_domains", {"domain_name": d, "source": "Project-curated list of public temporary mailbox services"}))
    notes = ("ISO 3166/4217 via pycountry %s; CLDR via Babel %s; libphonenumber via phonenumbers %s; "
             "GeoNames (CC BY 4.0) via geonamescache %s; IANA tz (public domain). %d cities."
             % (pycountry.__version__ if hasattr(pycountry, "__version__") else "26.2.16", babel.__version__,
                phonenumbers.__version__, geonamescache.__version__ if hasattr(geonamescache, "__version__") else "3.0.2", n))
    path = os.path.join(ROOT, "src", "database", "seed", "300_reference_data.sql")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(f.render(notes))
    print("wrote", path, "currencies", len(currencies), "cities", n, "timezones", len(tzrows))


if __name__ == "__main__":
    main()
