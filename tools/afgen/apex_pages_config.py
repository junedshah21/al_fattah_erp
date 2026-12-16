"""Configuration dashboard and the 57 configuration screens."""
import apexgen as A


def build():
    return []


# Shared LOVs. Reference data is global (not tenant-scoped); tenant data LOVs read the secure views.
LOVS = {
    "countries": ("COUNTRIES", "select country_name d, country_code r from cfg_countries where status = 'ACTIVE' order by 1"),
    "languages": ("LANGUAGES", "select language_name || case when native_name is not null and native_name <> language_name "
                               "then ' - ' || native_name end d, language_code r from cfg_languages where status = 'ACTIVE' order by 1"),
    "currencies": ("CURRENCIES", "select currency_code || ' - ' || currency_name d, currency_code r from cfg_currencies "
                                 "where status = 'ACTIVE' order by 1"),
    "time-zones": ("TIME ZONES", "select distinct tz_name d, tz_name r from cfg_time_zones where status = 'ACTIVE' order by 1"),
}


def lov(ident, name, query):
    return A.c("lov", ident, name=name).add(
        A.g("source", type="sqlQuery", sqlQuery=A.sql(query)),
        A.g("columnMapping", **{"return": "R", "display": "D"}))


def write_lovs(extra=None):
    allv = dict(LOVS)
    allv.update(extra or {})
    for ident, (name, q) in sorted(allv.items()):
        A.write(f"shared-components/lovs/{ident}.apx", A.render(lov(ident, name, q)))
