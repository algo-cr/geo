require "rtree"
require "geohash"
require "./geo/errors"
require "./geo/geometry"
require "./geo/wkb"
require "./geo/geohash"
require "./geo/rtree"

# Pure-Crystal geospatial engine and R*-Tree spatial index.
#
# `Geo` provides:
# - **OGC Simple Features geometries:** `Point`, `LineString`, `Polygon` (with
#   interior holes and SIMD/NEON-accelerated point-in-ring edge tables),
#   `MultiPoint`, `MultiLineString`, `MultiPolygon`, `GeometryCollection`,
#   `BBox`, `EMPTY` geometries, and SRID metadata.
# - **Interchange codecs:**
#   - WKT and PostGIS EWKT (`Geometry.from_wkt`, `Geometry#to_wkt`, `Geometry#to_ewkt`)
#   - OGC WKB and PostGIS EWKB in NDR/XDR byte orders (`WKB.encode`, `WKB.decode`,
#     `Geometry.from_wkb`, `Geometry#to_wkb`, `Geometry#to_ewkb`)
#   - GeoJSON (`Geometry.from_geojson`, `Geometry#to_geojson`)
#   - Base32 Geohash (`Geohash.encode`, `Geohash.decode`, `Geohash.decode_bbox`)
# - **Spatial predicates, measurements, and constructive operations:**
#   `distance`, `distance_sphere`, `contains?`, `within?`, `covers?`,
#   `covered_by?`, `intersects?`, `disjoint?`, `touches?`, `crosses?`,
#   `overlaps?`, `equals?`, `dwithin?`, `is_valid?`, `area`, `length`,
#   `perimeter`, `centroid`, `envelope`, `convex_hull`, and `simplify`.
# - **Spatial indexing:** generic 2D R*-Tree (`RTree`) with Sort-Tile-Recursive
#   (STR) bulk loading, dynamic insert/delete, range queries, and k-nearest
#   neighbors.
#
# ```
# require "geo"
#
# sf = Geo::Geometry.from_wkt("SRID=4326;POINT(-122.4194 37.7749)").as(Geo::Point)
# nyc = Geo::Point.new(-74.0060, 40.7128, srid: 4326)
#
# km = Geo.distance_sphere(sf, nyc) / 1000.0
# hash = Geo::Geohash.encode(sf.y, sf.x, precision: 7) # => "9q8yyk8"
#
# square = Geo::Geometry.from_wkt("POLYGON((0 0, 10 0, 10 10, 0 10, 0 0))").as(Geo::Polygon)
# Geo.contains?(square, Geo::Point.new(5.0, 5.0)) # => true
# Geo.area(square)                                # => 100.0
#
# tree = Geo::RTree(String).bulk_load([{sf.bbox, "SF"}, {nyc.bbox, "NYC"}])
# tree.nearest(-73.98, 40.75, 1).first[0] # => "NYC"
# ```
module Geo
  # Semantic version of the `geo` shard.
  VERSION = "1.0.0"
end
