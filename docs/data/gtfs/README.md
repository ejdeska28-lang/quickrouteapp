# Manila City GTFS

Subset of the Sakay.ph / DOTC Philippine GTFS feed (about 2013–15), clipped to
the **City of Manila** (PSGC 1380600000 boundary,
faeldon/philippines-json-maps 2023). These are historical schedule estimates,
not evidence of current service.

531 stops · 599 routes (561 jeepney, 36 bus, LRT-1, LRT-2) · 663 trips · 7
service calendars

## How it was built
1. **Patched** (`tools/patch_gtfs.py`): calendar dates stretched to 2020-01-01 – 2035-12-31,
   blank `route_short_name` filled from the LTFRB code, and a Sunday LRT-1 trip added
   (`882223_sun`, service `FIX_SUNDAY`) because the source has no Sunday service toward Baclaran.
2. **Clipped** (`tools/clip_gtfs.py`): trips were cut into runs of consecutive kept stops; a run
   of 2+ stops becomes its own trip (suffix `_a`, `_b`, as for trips `726109`, `726259` and
   `726260`), so no fake ride crosses a gap outside the city. Stop times were re-based so each
   run starts at 00:00:00. Shapes were cut to the part inside the polygon. The clipping
   tolerance is unresolved: the manifest records 50 m, while an earlier version of this README
   named a 0-metre command.
3. **Cleaned up**: routes, services, agencies, stops and shapes left unused are removed.
   PNR Metro Commuter (`ROUTE_880872`) is excluded because it has no service in Manila, and
   MRT-3 does not enter the City of Manila.

Some trips therefore contain only the Manila portion of their original itinerary. Some
LTFRB stop names say Quezon City or Caloocan; those are LTFRB's labels, and the coordinates
are inside the boundary.

The preprocessing scripts referenced above are not checked in, so the exact transformations
and boundary tolerance cannot be independently reproduced from this repository. The calendar
extension does not indicate that these services operate today.

Original data: Metro Manila jeepney, bus and LRT services. See [LICENSE.md](LICENSE.md) for
the DOTC data terms, [data provenance](../README.md) for source and validation details, and
the [manifest](../reference/manifest.json), [route-mode mapping](../reference/route_modes.csv),
and [fare configuration](../reference/fare_config.json) for related reference data.