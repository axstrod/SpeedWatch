"""Write the counts, straight from the database: report.md to read, counts.xlsx to sort."""
OFF = "lifecycle in('active','listed') and is_primary=1 and verification!='needs_review'"
CITY = "source_id!='osm'"


def sections(c):
    pick = lambda t: f"sum(feature_type in ({t}) and {CITY}), sum(feature_type in ({t}) and not {CITY})"
    return [
        ("Sources", """select s.source_id, s.agency, s.layer, s.server_count, (select count(*) from records r where r.source_id=s.source_id),
            substr(s.last_success,1,10), s.app_use, s.license, s.credit, s.last_error, s.url from sources s""",
         ["source", "agency", "layer", "on server", "in database", "fetched", "app use", "license", "credit", "problem", "address"]),
        ("Records by type", f"""select feature_type, case when {CITY} then 'City or state' else 'OpenStreetMap' end, count(*), sum(lifecycle='active'),
            sum(lifecycle='listed'), sum(lifecycle='proposed'), sum(lifecycle in('removed','cancelled','inactive','gone_from_source')),
            sum(verification='needs_review'), coalesce(sum(is_stale=1),0), sum(is_stale is null), sum(is_primary=0), sum({OFF}) from records group by 1,2 order by 1,2""",
         ["type", "from", "records", "active", "listed, no status", "proposed", "removed or off", "needs review", "last update over 5 years ago", "no update date",
          "duplicates", "in service, once each"]),
        ("By municipality", f"""select municipality, county,
            {pick("'STOP_SIGN'")}, sum(feature_type like 'STOP_%' and feature_type!='STOP_SIGN' and {CITY}),
            sum(feature_type='TRAFFIC_SIGNAL_INTERSECTION' and {CITY}),
            sum(feature_type='TRAFFIC_SIGNAL_NODE'), {pick("'YIELD_SIGN'")}, sum(feature_type='WARNING_SIGN'),
            {pick("'PEDESTRIAN_FLASHING_BEACON','FLASHING_BEACON','OVERHEAD_FLASHER'")}, sum(feature_type='HAWK_BEACON'), sum(feature_type='RADAR_FEEDBACK_DEVICE'),
            (select group_concat(distinct agency) from sources s where s.source_id in (select distinct source_id from records q where q.municipality=r.municipality
              and q.source_id not in('osm','caltrans_intersections') group by q.source_id having count(*)>=20))
            from records r where {OFF} and municipality is not null and municipality!='Outside the nine counties' group by 1 order by 2,1""",
         ["municipality", "county", "stop signs, city list", "stop signs, only in OpenStreetMap", "stop-controlled intersections, city or state list",
          "signal intersections, city or state list", "signal points, OpenStreetMap (several per junction)", "yield signs, city", "yield signs, only OSM", "warning signs, city",
          "beacons, city", "beacons, only OSM", "HAWK", "radar signs", "agencies with a list here (20 or more records)"]),
        ("By municipality and type", f"""select municipality, feature_type, case when {CITY} then 'City or state' else 'OpenStreetMap' end, count(*), sum({OFF})
            from records group by 1,2,3 order by 1,2,3""", ["municipality", "type", "from", "all records", "in service, once each"]),
        ("Links", "select kind, why, count(*), round(avg(distance_m),1) from links group by 1,2 order by 1", ["kind", "why", "pairs", "average metres apart"]),
        ("Needs review", """select source_id, review, count(*) from (select source_id, case when review like '%conflicts with%' then 'conflicts with a working signal' else review
            end review from records where verification='needs_review') group by 1,2 order by 3 desc""", ["source", "why", "records"]),
    ]


def write(c, data):
    import openpyxl
    from openpyxl.styles import Alignment, Font
    wb = openpyxl.Workbook()
    wb.remove(wb.active)
    with open(f"{data}/report.md", "w") as o:
        o.write("# Traffic-control database: counts\n\nMade by tools/controls. An intersection record is never counted as a sign.\n")
        for t, sql, head in sections(c):
            rows = [tuple(r) for r in c.execute(sql)]
            ws = wb.create_sheet(t)
            ws.append(head)
            for r in rows:
                ws.append(r)
            for i, h in enumerate(head):
                ws.cell(1, i + 1).font = Font(bold=True)
                ws.cell(1, i + 1).alignment = Alignment(wrap_text=True, vertical="top")
                w = max([len(str(r[i])) for r in rows if r[i] is not None] + [10])
                ws.column_dimensions[openpyxl.utils.get_column_letter(i + 1)].width = min(w + 2, 60)
            ws.freeze_panes = "B2"
            ws.auto_filter.ref = ws.dimensions
            if t != "By municipality and type":       # long: only in the spreadsheet
                f = lambda v: "" if v is None else f"{v:,}" if isinstance(v, int) else str(v).replace("|", "/")
                o.write(f"\n## {t}\n\n| " + " | ".join(head) + " |\n|" + "---|" * len(head) + "\n")
                o.writelines("| " + " | ".join(map(f, r)) + " |\n" for r in rows)
    wb.save(f"{data}/counts.xlsx")
