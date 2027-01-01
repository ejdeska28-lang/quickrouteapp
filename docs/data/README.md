# Transit data provenance and limits

Source review last accessed **2026-12-29**. An official source or an access date
does not guarantee that its information remains current after that date.

## Dataset and source records

### Historical Manila GTFS

- **Source:** [Sakay.ph Metro Manila GTFS](https://github.com/sakayph/gtfs), based
  on DOTC data. The Sakay.ph repository describes the feed as Metro Manila data
  released for the Philippine Transit App Challenge and says its `dotc` branch
  contains original DOTC data.
- **Coverage:** A processed subset clipped to the City of Manila; jeepney, bus,
  LRT-1, and LRT-2 route records. It is not a complete Metro Manila network.
- **Publication/effective date:** The project documents the source as circa
  2013–2015. The precise upstream snapshot, publication date, and service
  effective dates are not recorded. `feed_info.txt` identifies Sakay.ph as the
  publisher but has no feed start/end dates.
- **Build date:** The local [manifest](reference/manifest.json) records
  2026-10-22. This is the processed snapshot's build date, not the transit
  data's effective date.
- **Type and verification:** Historical, preprocessed GTFS. Internal identifiers
  and references were structurally checked; current routes, operating times,
  and real-world service were not verified.
- **Limits:** The local calendar range was patched to 2020-01-01 through
  2035-12-31. Those dates must not be interpreted as evidence that the services
  run today. The feed has no `calendar_dates.txt`, no GTFS fare tables, and no
  reliable holiday exceptions. All 663 trips have frequency rows, so headways
  are estimates rather than confirmed live departures.

### LRT-1 official operating-hours reference

- **Operator/source:** [LRMC Operating Hours](https://lrmc.ph/our-business-featured/operating-hours/);
  the page publishes the [Train Service Hours image](https://i0.wp.com/lrmc.ph/wp-content/uploads/2025/06/New-Adjusted-Train-Service-Hours.png?resize=1024%2C576&ssl=1).
- **Coverage/type:** Official graphic of first and last departures from the two
  terminal stations for weekdays and weekends/holidays. It is not a
  machine-readable timetable and does not provide a departure time at every
  Manila-area station or train headways.
- **Effective date:** The image states **2025-03-26**. The page was accessed
  2026-12-29; no separate publication date was shown.
- **Verification/limits:** The image's terminal times match the values recorded
  in [service_schedules.json](reference/service_schedules.json). That file is
  reference metadata only and is not read by either planner. These terminal
  departures therefore do not currently constrain route availability.
- **Station-signage reference:** A user-provided photo shared 2026-12-29
  (reported recently taken) shows Abad Santos station, southbound, opening at
  04:30 weekdays / 05:00 weekends and holidays, and closing at 22:58 / 21:58.
  No effective date is visible. The photo also shows station closing times for
  other stations; only the clearly identified Abad Santos hours are recorded
  here. Treat these as posted reference hours, not train departures or live
  service status.
- **Route coverage reference:** [LRMC Train Route](https://lrmc.ph/our-business-featured/train-route/)
  publishes a graphical route map, not a GTFS feed.

### LRT-1 temporary holiday advisory

- **Source:** [LRMC advisory published 2026-12-18](https://lrmc.ph/2026/12/18/lrt-1-to-implement-shortened-train-operating-hours-on-december-24-and-31-2026/).
- **Validity:** Special hours for 2026-12-24 and 2026-12-31; the article also
  describes the holiday hours for 2026-12-25 and 2027-01-01.
- **Type/limits:** Official, date-bounded advisory published as a web article
  and image. It is not a regular timetable or machine-readable schedule and is
  not copied into the permanent service data.

### LRT-2 official station-hours reference

- **Operator/source:** [LRTA Train Operating Schedule](https://www.lrta.gov.ph/train-operating-schedule/)
  and its [station closing-time graphic](https://www.lrta.gov.ph/wp-content/uploads/2025/12/Closing-Time-of-Stations-1024x1024.jpg).
- **Coverage/type:** The official page lists direction-specific station
  closing times, says all stations open daily at 04:50, and notes that the
  closing schedule includes weekends and holidays. The information is a
  graphic, not a machine-readable timetable or headway feed.
- **Effective/publication date:** Neither date is stated on the page/graphic.
  The page and image were accessed 2026-12-29; the image's URL path alone is
  not treated as an effective date.
- **Verification/limits:** The graphic matches the values recorded in
  [service_schedules.json](reference/service_schedules.json), but that JSON is
  not read by either planner. The published station hours do not establish
  current train departures or headways. LRTA's [2026-10-29 operations report](https://www.lrta.gov.ph/train-operations-report-2026-10-29/)
  reports that operations commenced at 05:00 that day; it is a dated status
  report, not a recurring schedule.

### Jeepney and city-bus schedules

- **Organizations checked:** [LTFRB](https://www.ltfrb.gov.ph/) and
  [DOTr](https://dotr.gov.ph/), accessed 2026-12-29.
- **Finding:** The official landing pages returned HTTP 403 to the research
  fetch, so their current route or schedule records could not be inspected.
  The [data.gov.ph GTFS search URL](https://data.gov.ph/dataset?search=GTFS)
  returned only a client-rendered application shell, not verifiable dataset
  results.
- **Status:** No current, authoritative, machine-readable jeepney or city-bus
  operating schedule was verified in this review. The historical GTFS remains
  the only schedule-like source in the app; do not infer current headways from
  it.

## Checked-in feed audit

| File/data | Records | Findings |
|---|---:|---|
| Stops | 531 | Coordinates are Manila-focused (latitude 14.5602–14.6362, longitude 120.959–121.026). |
| Routes | 599 | 561 jeepney, 36 bus, 1 LRT-1, and 1 LRT-2 route record. |
| Trips / stop times | 663 / 11,174 | Each trip has stop times; sequences and times passed the checked structural consistency tests. |
| Frequencies | 663 | Every trip has a frequency row; all checked headways and windows are positive and ordered. |
| Service calendars | 7 | Every calendar row spans 2020-01-01–2035-12-31, including the added `FIX_SUNDAY` service. |
| Shapes | 125 points | Five IDs are referenced by 31 of 663 trips; the other 632 trips have no shape reference. No dangling references or duplicate shape-point sequences were found. Some shapes are reverse-direction traversals; the largest stop-to-shape offset is about 390 m. |
| Route-mode mapping | 599 | All route IDs have one mapping in `reference/route_modes.csv`; road `fare_class` values are intentionally blank because the feed does not establish vehicle classification. |

Primary IDs are unique, and route, service, trip, stop, frequency, and stop-time
references resolve in the checked files. The GTFS checks establish structural
consistency only; they do not establish schedule or route accuracy.

The planners only return map geometry when the selected ride's shape reference
is unambiguous, stop order follows the shape, each stop is within 200 metres of
it, and adjacent shape points are no more than 5 kilometres apart. Otherwise
they keep the itinerary's boarding and alighting stops but do not draw a
backend GTFS-shape polyline. The Flutter client can request an OSRM driving
approximation through ordered bus/jeepney stops when no shape is available;
that road-routed line is distinct from a verified operator path. These limits
validate data consistency; they do not verify that a historical path is
currently operated.

The optional map-detail overlay uses the 16 stop records whose names end in
`LRT` as station markers. It is a historical, Manila-only subset from the
2013–2015 feed, not a complete or current station directory; the extra names
and locations are not evidence of present-day service or coverage. The overlay
is shown only when Simple Map is off and the map is zoomed in, and its legend
identifies the source limitation.

The two rail records are only the portions represented in this Manila subset:
12 LRT-1 stops from Vito Cruz through R. Papa, and 4 LRT-2 stops from Recto
through V. Mapa. They are not full-line station coverage. The feed contains no
UV Express service and does not distinguish modern from traditional jeepneys
or ordinary from air-conditioned buses. Road itineraries without a verified
`fare_class` keep their route and scalar passenger fares unavailable; the
planner must not guess a cheaper class. Where a valid road distance exists,
`fare_range` can show an explicitly provisional range across the configured
candidate schedules. `fare_config.json` records the submitted LTFRB guides
effective 2026-09-28, but current applicability has not been independently
verified. Fractional-kilometer charging is unresolved; the separate range
policy brackets adjacent whole-kilometer scenario calculations and is not an
official charging rule. UV Express rates are reference-only and are not
enabled for route generation or fare ranges.

## Processing history and unresolved provenance

The [GTFS README](gtfs/README.md) records that preparation extended calendar
dates, filled blank route short names, added a Sunday LRT-1 trip, clipped trips
to the Manila boundary, and removed unused records. The referenced
`tools/patch_gtfs.py` and `tools/clip_gtfs.py` scripts are not present in this
repository, so the exact transformations cannot be reproduced or independently
audited from the checked-in source.

There is also a documented boundary-tolerance conflict: the manifest records
50 metres, while the earlier GTFS README named a 0-metre clipping command.
Because the processing scripts are absent, this review does not choose between
those claims. Do not use the tolerance as a verified geographic guarantee.

No historical GTFS files were replaced or edited for this review. Do not treat
an official station-hours graphic as proof of a trip departure or frequency,
or a temporary advisory as a permanent schedule.
