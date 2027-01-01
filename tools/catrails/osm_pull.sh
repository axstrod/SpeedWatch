set -e
cd /home/user/work/osm
osmium tags-filter ca.osm.pbf w/highway=path,track,bridleway,cycleway,footway -o ways.pbf -O &
osmium tags-filter ca.osm.pbf nwr/leisure=park,nature_reserve,track,pitch,sports_centre,recreation_ground,bmx nwr/boundary=protected_area,national_park nwr/sport nwr/landuse=recreation_ground nwr/cycling nwr/route=mtb nwr/place=city,town,village -o areas.pbf -O &
wait
osmium export ways.pbf --geometry-types=linestring -f geojsonseq -x print_record_separator=false -a type,id -o ways.geojsonl -O &
osmium export areas.pbf -f geojsonseq -x print_record_separator=false -a type,id -o areas.geojsonl -O &
wait; ls -la
